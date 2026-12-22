package server

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// The browser terminal. It is the one place terminal bytes cross HTTP, and
// only to the local panel:
//
//   - the caller must be the local identity on a loopback connection
//     (guardTerminal checks the peer and Host before authentication; the
//     handlers check the identity, so a paired device is refused even if it
//     reached the host through a local proxy);
//   - the WebSocket upgrade must carry an Origin naming this control center;
//   - the upgrade must present a one-time token, issued by a same-origin POST
//     (createRunTerminalSession) for that run, unused and under 30 s old. A
//     page on another origin can neither make that POST (cross-origin
//     protection) nor read its answer, so it cannot open a terminal.
const (
	terminalGrantTTL = 30 * time.Second
	// terminalGrantLimit bounds outstanding tokens; the panel needs one.
	terminalGrantLimit = 32
	// terminalMessageLimit bounds every message read from the browser.
	terminalMessageLimit = 64 << 10
	terminalMaxSize      = 1000
)

// TerminalProcess is one tmux client attached under a pseudo-terminal.
type TerminalProcess interface {
	io.ReadWriter
	Resize(cols, rows uint16) error
	// Close ends this client and releases its terminal. The tmux session
	// and its windows keep running.
	Close() error
}

// TerminalAttacher attaches a new client to a prepared tmux session.
type TerminalAttacher func(ctx context.Context, target livestate.TerminalTarget, cols, rows uint16) (TerminalProcess, error)

type grant[T any] struct {
	target  T
	expires time.Time
}

// oneTimeGrants holds one-time tokens for connections to a target. Each kind
// of connection has its own set: a token to watch an agent opens no terminal.
type oneTimeGrants[T interface{ Owner() string }] struct {
	mu     sync.Mutex
	now    func() time.Time
	grants map[string]grant[T]
}

// terminalGrants are the tokens for a run's terminal.
type terminalGrants = oneTimeGrants[livestate.TerminalTarget]

var errTooManyTerminalGrants = errors.New("too many terminal connections are being opened")

func (g *oneTimeGrants[T]) clock() time.Time {
	if g.now != nil {
		return g.now()
	}
	return time.Now()
}

func (g *oneTimeGrants[T]) issue(target T) (string, time.Time, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	now := g.clock()
	for token, grant := range g.grants {
		if !now.Before(grant.expires) {
			delete(g.grants, token)
		}
	}
	if len(g.grants) >= terminalGrantLimit {
		return "", time.Time{}, errTooManyTerminalGrants
	}
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		return "", time.Time{}, err
	}
	token := base64.RawURLEncoding.EncodeToString(raw)
	if g.grants == nil {
		g.grants = make(map[string]grant[T])
	}
	expires := now.Add(terminalGrantTTL)
	g.grants[token] = grant[T]{target: target, expires: expires}
	return token, expires, nil
}

// redeem consumes token. It succeeds once, before expiry, for its own run or
// agent.
func (g *oneTimeGrants[T]) redeem(token, owner string) (T, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	var none T
	held, ok := g.grants[token]
	if !ok {
		return none, false
	}
	delete(g.grants, token)
	if !g.clock().Before(held.expires) || held.target.Owner() != owner {
		return none, false
	}
	return held.target, true
}

// browserOrigin is true when the request names this exact origin. Unlike the
// general rule, a missing Origin is refused: only a browser opens this socket.
func browserOrigin(r *http.Request) bool {
	values := r.Header.Values("Origin")
	if len(values) != 1 {
		return false
	}
	origin, err := url.Parse(values[0])
	scheme := "http"
	if r.TLS != nil {
		scheme = "https"
	}
	return err == nil && origin.Scheme == scheme && origin.Host != "" && strings.EqualFold(origin.Host, r.Host) &&
		origin.User == nil && origin.Path == "" && origin.RawQuery == ""
}

func localIdentity(ctx context.Context) bool {
	id, ok := auth.FromContext(ctx)
	return ok && id.Kind == "local"
}

type terminalControl struct {
	Type string `json:"type"`
	Cols int    `json:"cols"`
	Rows int    `json:"rows"`
}

func (a *api) streamRunTerminal(log *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, err := (auth.Loopback{}).Authorize(r); err != nil || !localIdentity(r.Context()) {
			writeError(w, http.StatusForbidden, "local_terminal_only", "Open the terminal from the panel on the host machine.")
			return
		}
		if !browserOrigin(r) {
			writeError(w, http.StatusForbidden, "origin_not_allowed", "The terminal opens only from this control center's own page.")
			return
		}
		target, ok := a.terminals.redeem(r.URL.Query().Get("token"), r.PathValue("runId"))
		if !ok {
			writeError(w, http.StatusForbidden, "terminal_token_invalid", "The terminal token is missing, used or expired. Reconnect from the panel.")
			return
		}
		// Accept checks Origin against Host once more and answers the upgrade.
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer conn.CloseNow()
		conn.SetReadLimit(terminalMessageLimit)

		ctx, cancel := context.WithCancel(r.Context())
		defer cancel()
		proc, err := a.attach(ctx, target, 80, 24)
		if err != nil {
			log.Warn("terminal attach failed", "run", target.Run, "session", target.Session, "err", err)
			_ = conn.Close(websocket.StatusInternalError, "could not attach to the tmux session")
			return
		}
		log.Info("terminal attached", "run", target.Run, "session", target.Session)

		output := make(chan struct{})
		go func() {
			defer close(output)
			buf := make([]byte, 32<<10)
			for {
				n, err := proc.Read(buf)
				if n > 0 {
					if werr := conn.Write(ctx, websocket.MessageBinary, buf[:n]); werr != nil {
						break
					}
				}
				if err != nil {
					break
				}
			}
			// The client exited: detached, or the session ended.
			_ = conn.Close(websocket.StatusNormalClosure, "detached")
			cancel()
		}()

		for {
			kind, data, err := conn.Read(ctx)
			if err != nil {
				break
			}
			if kind == websocket.MessageBinary {
				if _, err := proc.Write(data); err != nil {
					break
				}
				continue
			}
			var msg terminalControl
			if json.Unmarshal(data, &msg) != nil || msg.Type != "resize" {
				continue
			}
			_ = proc.Resize(clampSize(msg.Cols), clampSize(msg.Rows))
		}
		cancel()
		_ = proc.Close()
		<-output
		log.Info("terminal detached", "run", target.Run, "session", target.Session)
	}
}

func clampSize(n int) uint16 {
	return uint16(min(max(n, 1), terminalMaxSize))
}
