package server

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/coder/websocket"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// The read-only console of a running agent. A pipeline agent takes no input
// from a person, so there is no path for any: nothing here has a way to write
// to the agent, and the socket closes on the first message a browser sends.
//
// It attaches no tmux client, not even a read-only one. A client would count
// in tmux's session_attached, and Gas City keeps an attached session awake
// (gc 1.5.3, cmd/gc/compute_awake_set.go: "attached override"); it could also
// resize the agent's window. `tmux capture-pane` does neither.
//
// Who may open it is decided as for a run's terminal (terminal_stream.go).

// ConsoleReader reads what an agent's screen shows now. errConsoleEnded says
// the agent's session or program is over.
type ConsoleReader interface {
	Screen(ctx context.Context) (apigen.AgentConsoleEvent, error)
}

// ConsoleOpener returns the reader for a prepared agent session.
type ConsoleOpener func(target livestate.AgentConsoleTarget) ConsoleReader

var errConsoleEnded = errors.New("the agent's session ended")

// consoleGrants are the tokens for an agent's console.
type consoleGrants = oneTimeGrants[livestate.AgentConsoleTarget]

const (
	// A screen is read this often while it changes, and less often, up to
	// consoleIdle, while it does not.
	consoleBusy = 400 * time.Millisecond
	consoleIdle = 2 * time.Second
	// consoleReadTimeout bounds one read and one message to the browser.
	consoleReadTimeout = 10 * time.Second
	// consoleReadFailures is how many reads in a row may fail before the view
	// gives up; an ended session is not a failure.
	consoleReadFailures = 5
)

type consolePreparer interface {
	PrepareAgentConsole(ctx context.Context, id string) (livestate.AgentConsoleTarget, error)
}

func (a *api) CreateAgentConsole(ctx context.Context, req apigen.CreateAgentConsoleRequestObject) (apigen.CreateAgentConsoleResponseObject, error) {
	if !localIdentity(ctx) {
		return apigen.CreateAgentConsole403JSONResponse{Error: "local_terminal_only", Message: "Watch an agent from the panel on the host machine."}, nil
	}
	source, ok := a.source.(consolePreparer)
	if !ok {
		return apigen.CreateAgentConsole409JSONResponse{Error: "terminal_unavailable", Message: "The terminal service is unavailable."}, nil
	}
	target, err := source.PrepareAgentConsole(ctx, req.AgentId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.CreateAgentConsole404JSONResponse{Error: "not_found", Message: "No such agent session on this rig."}, nil
	}
	var token string
	var expires time.Time
	if err == nil {
		token, expires, err = a.consoles.issue(target)
	}
	if body, ok := terminalFailure(err); ok {
		return apigen.CreateAgentConsole409JSONResponse(body), nil
	}
	if body, ok := upstream(err); ok {
		return apigen.CreateAgentConsole502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(body)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.CreateAgentConsole200JSONResponse{AgentId: target.Agent, Session: target.Session, Token: token, ExpiresAt: expires.UTC()}, nil
}

func (a *api) streamAgentConsole(log *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, err := (auth.Loopback{}).Authorize(r); err != nil || !localIdentity(r.Context()) {
			writeError(w, http.StatusForbidden, "local_terminal_only", "Watch an agent from the panel on the host machine.")
			return
		}
		if !browserOrigin(r) {
			writeError(w, http.StatusForbidden, "origin_not_allowed", "The console opens only from this control center's own page.")
			return
		}
		target, ok := a.consoles.redeem(r.URL.Query().Get("token"), r.PathValue("agentId"))
		if !ok {
			writeError(w, http.StatusForbidden, "terminal_token_invalid", "The console token is missing, used or expired. Reconnect from the panel.")
			return
		}
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer conn.CloseNow()
		log.Info("agent console opened", "agent", target.Agent, "session", target.Session)
		// CloseRead discards control frames and closes the connection, unread,
		// on a data message; ctx ends with the connection.
		code, reason := watchConsole(conn.CloseRead(r.Context()), conn, a.console(target))
		_ = conn.Close(code, reason)
		log.Info("agent console closed", "agent", target.Agent, "session", target.Session, "reason", reason)
	}
}

// watchConsole sends the screen whenever it changed until the agent ends or
// the viewer leaves, and returns how to close the connection.
func watchConsole(ctx context.Context, conn *websocket.Conn, console ConsoleReader) (websocket.StatusCode, string) {
	send := func(event apigen.AgentConsoleEvent) error {
		data, err := json.Marshal(event)
		if err != nil {
			return err
		}
		ctx, cancel := context.WithTimeout(ctx, consoleReadTimeout)
		defer cancel()
		return conn.Write(ctx, websocket.MessageText, data)
	}
	var last *apigen.AgentConsoleEvent
	pause, failures := consoleBusy, 0
	for {
		readCtx, cancel := context.WithTimeout(ctx, consoleReadTimeout)
		screen, err := console.Screen(readCtx)
		cancel()
		ended := errors.Is(err, errConsoleEnded)
		switch {
		case ctx.Err() != nil:
			return websocket.StatusNormalClosure, "closed"
		case err != nil && !ended:
			if failures++; failures >= consoleReadFailures {
				return websocket.StatusInternalError, "could not read the agent's screen"
			}
		default:
			failures = 0
		}
		// A program that ended may leave its last screen behind.
		if (err == nil || ended) && screen.Lines != nil && (last == nil || !sameScreen(*last, screen)) {
			if send(screen) != nil {
				return websocket.StatusNormalClosure, "closed"
			}
			last, pause = &screen, consoleBusy
		} else {
			pause = min(pause*3/2, consoleIdle)
		}
		if ended {
			_ = send(apigen.AgentConsoleEvent{Type: apigen.ConsoleEnded})
			return websocket.StatusNormalClosure, "ended"
		}
		select {
		case <-ctx.Done():
			return websocket.StatusNormalClosure, "closed"
		case <-time.After(pause):
		}
	}
}

func sameScreen(a, b apigen.AgentConsoleEvent) bool {
	return a.Cols == b.Cols && a.Rows == b.Rows && a.CursorCol == b.CursorCol && a.CursorRow == b.CursorRow &&
		a.CursorVisible == b.CursorVisible && slices.Equal(a.Lines, b.Lines)
}

type tmuxConsole struct{ target livestate.AgentConsoleTarget }

func openTmuxConsole(target livestate.AgentConsoleTarget) ConsoleReader { return tmuxConsole{target} }

const consoleFormat = "#{pane_width} #{pane_height} #{cursor_x} #{cursor_y} #{cursor_flag} #{pane_dead}"

// Screen asks tmux, in one call, whose session this is, the pane's size and
// cursor, and what it shows. These are the only tmux commands the console
// runs; each one only prints.
func (c tmuxConsole) Screen(ctx context.Context) (apigen.AgentConsoleEvent, error) {
	pane := c.target.Target + ":"
	cmd := exec.CommandContext(ctx, c.target.Tmux, "-S", c.target.Socket,
		"show-environment", "-t", c.target.Target, "GC_SESSION_ID", ";",
		"display-message", "-p", "-t", pane, consoleFormat, ";",
		"capture-pane", "-p", "-e", "-N", "-t", pane)
	cmd.Env = terminalEnv(os.Environ())
	out, err := cmd.Output()
	var exit *exec.ExitError
	switch {
	case ctx.Err() != nil:
		return apigen.AgentConsoleEvent{}, ctx.Err()
	case errors.As(err, &exit):
		// tmux answered that the session, or its whole server, is gone.
		return apigen.AgentConsoleEvent{}, errConsoleEnded
	case err != nil:
		return apigen.AgentConsoleEvent{}, fmt.Errorf("run tmux: %w", err)
	}
	return parseConsole(out, c.target.Agent)
}

func parseConsole(out []byte, agent string) (apigen.AgentConsoleEvent, error) {
	owner, rest, _ := bytes.Cut(out, []byte("\n"))
	if string(owner) != "GC_SESSION_ID="+agent {
		// A tmux server that restarted numbers its sessions from the start.
		return apigen.AgentConsoleEvent{}, errConsoleEnded
	}
	facts, body, _ := bytes.Cut(rest, []byte("\n"))
	var n [6]int
	fields := strings.Fields(string(facts))
	if len(fields) != len(n) {
		return apigen.AgentConsoleEvent{}, errors.New("unexpected pane description from tmux")
	}
	for i, field := range fields {
		value, err := strconv.Atoi(field)
		if err != nil {
			return apigen.AgentConsoleEvent{}, errors.New("unexpected pane description from tmux")
		}
		n[i] = value
	}
	screen := apigen.AgentConsoleEvent{Type: apigen.ConsoleScreen, Cols: n[0], Rows: n[1], CursorCol: n[2], CursorRow: n[3], CursorVisible: n[4] != 0,
		Lines: consoleLines(string(bytes.TrimSuffix(body, []byte("\n"))))}
	if n[5] != 0 {
		return screen, errConsoleEnded
	}
	return screen, nil
}

// consoleLines splits a captured pane into rows and keeps text and SGR
// colours only. The agent decides what its screen says: a hyperlink (OSC 8)
// or any other sequence is dropped. tmux writes a cell of the line drawing
// set between SO and SI; it becomes the Unicode character.
func consoleLines(text string) []string {
	rows := strings.Split(text, "\n")
	drawing := false
	for i, row := range rows {
		var line strings.Builder
		for j := 0; j < len(row); {
			switch b := row[j]; {
			case b == 0x1b:
				n, colour := escapeSequence(row[j:])
				if colour {
					line.WriteString(row[j : j+n])
				}
				j += n
				continue
			case b == 0x0e || b == 0x0f:
				drawing = b == 0x0e
			case b < 0x20 || b == 0x7f:
			case drawing && lineDrawing[b] != "":
				line.WriteString(lineDrawing[b])
			default:
				line.WriteByte(b)
			}
			j++
		}
		rows[i] = strings.ToValidUTF8(line.String(), "�")
	}
	return rows
}

// escapeSequence is the length of the escape sequence s starts with, and
// whether it is an SGR sequence (ESC [ digits ; : m).
func escapeSequence(s string) (int, bool) {
	if len(s) < 2 {
		return len(s), false
	}
	switch s[1] {
	case '[':
		plain := true
		for i := 2; i < len(s); i++ {
			switch b := s[i]; {
			case b >= 0x40 && b <= 0x7e:
				return i + 1, plain && b == 'm'
			case (b < '0' || b > '9') && b != ';' && b != ':':
				plain = false
			}
		}
		return len(s), false
	case ']', 'P', '_', '^', 'X':
		for i := 2; i < len(s); i++ {
			if s[i] == 0x07 {
				return i + 1, false
			}
			if s[i] == 0x1b && i+1 < len(s) && s[i+1] == '\\' {
				return i + 2, false
			}
		}
		return len(s), false
	}
	return 2, false
}

// lineDrawing is the DEC special graphics set, for the cells programs draw
// boxes with.
var lineDrawing = map[byte]string{'`': "◆", 'a': "▒", 'f': "°", 'g': "±", 'j': "┘", 'k': "┐", 'l': "┌", 'm': "└", 'n': "┼",
	'o': "⎺", 'p': "⎻", 'q': "─", 'r': "⎼", 's': "⎽", 't': "├", 'u': "┤", 'v': "┴", 'w': "┬", 'x': "│", 'y': "≤", 'z': "≥", '{': "π", '|': "≠", '}': "£", '~': "·"}
