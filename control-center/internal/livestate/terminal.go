package livestate

import (
	"context"
	"errors"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var runName = regexp.MustCompile(`^[a-z0-9][a-z0-9-]*$`)
var ErrTerminalUnavailable = errors.New("host terminal unavailable")

// OpenTerminal opens a host window; the pack resolves and verifies the
// assigned worktree. Neither the API nor gc receives terminal input/output.
func (c *Client) OpenTerminal(ctx context.Context, runID string) error {
	if !runName.MatchString(runID) {
		return ErrNotFound
	}
	return c.openHostTerminal(ctx, "terminal", "--desktop", runID)
}

// OpenAgentTerminal requests a host window for an existing agent. The pack
// rechecks the exact native tmux identity before attaching its read-only client.
func (c *Client) OpenAgentTerminal(ctx context.Context, id string) error {
	agent, err := c.AgentTerminalTarget(ctx, id)
	if err != nil {
		return err
	}
	return c.openHostTerminal(ctx, "agents", "--desktop", "attach", agent.Id)
}

// AgentTerminalTarget reads only the live identity needed to open a local viewer.
func (c *Client) AgentTerminalTarget(ctx context.Context, id string) (apigen.AgentSession, error) {
	agent, _, err := c.findAgent(ctx, id)
	if err == nil && (agent.State != "active" || agent.SessionName == "") {
		err = ErrTerminalUnavailable
	}
	return agent, err
}

// TerminalTarget is the run's tmux session (or opened IDE) as `bulletfarm
// terminal RUN --json` reports it. The pack owns the session name and the
// worktree check; the control center only attaches to what it names.
type TerminalTarget struct {
	Run      string `json:"run"`
	Session  string `json:"session"`
	Worktree string `json:"worktree"`
	Tmux     string `json:"tmux"`
	Socket   string `json:"socket"`
	Attached int    `json:"attached"`
	Opened   string `json:"opened"`
	Program  string `json:"program"`
}

// Owner is the run a grant for this target is for.
func (t TerminalTarget) Owner() string { return t.Run }

// AgentConsoleTarget is a running agent's tmux session as `bulletfarm agents
// attach SESSION --json` reports it, after the pack checked that the session
// is this agent's in this city. Target is tmux's own session ID, which, unlike
// the name, a later session of the same tmux server never takes over.
type AgentConsoleTarget struct {
	Agent   string `json:"agent"`
	Session string `json:"session"`
	Target  string `json:"target"`
	Tmux    string `json:"tmux"`
	Socket  string `json:"socket"`
}

// Owner is the agent a grant for this target is for.
func (t AgentConsoleTarget) Owner() string { return t.Agent }

var (
	tmuxSessionName = regexp.MustCompile(`^[A-Za-z0-9_-]+$`)
	tmuxSessionID   = regexp.MustCompile(`^\$[0-9]+$`)
)

// PrepareAgentConsole finds the tmux session of a running agent for a
// read-only view. It attaches nothing and changes nothing.
func (c *Client) PrepareAgentConsole(ctx context.Context, id string) (AgentConsoleTarget, error) {
	const op = "gc bulletfarm agents"
	var target AgentConsoleTarget
	_, err := c.AgentTerminalTarget(ctx, id)
	if errors.Is(err, ErrTerminalUnavailable) {
		return target, &TerminalError{Code: "agent_inactive", Message: "The agent is not running, so it has no console."}
	}
	if err != nil {
		return target, err
	}
	err = c.runJSON(ctx, op, &target, append(c.rigArgs(), "bulletfarm", "agents", "attach", id, "--json")...)
	var up *UpstreamError
	if errors.As(err, &up) && terminalCodes[up.Code] {
		msg, _, _ := strings.Cut(up.Detail, "\n")
		return AgentConsoleTarget{}, &TerminalError{Code: up.Code, Message: msg}
	}
	if err == nil && (target.Agent != id || !tmuxSessionName.MatchString(target.Session) || !tmuxSessionID.MatchString(target.Target) ||
		!filepath.IsAbs(target.Tmux) || !filepath.IsAbs(target.Socket)) {
		err = asUpstream(op, errors.New("unexpected agent console"))
	}
	if err != nil {
		return AgentConsoleTarget{}, err
	}
	return target, nil
}

// TerminalError is a refusal the operator can act on. Code is one of
// no_worktree, tmux_missing, harness_missing, ide_missing, ide_failed,
// agent_inactive, terminal_unavailable or bad_request.
type TerminalError struct {
	Code    string
	Message string
}

func (e *TerminalError) Error() string { return e.Message }

var terminalCodes = map[string]bool{
	"no_worktree": true, "tmux_missing": true, "harness_missing": true,
	"ide_missing": true, "ide_failed": true, "terminal_unavailable": true, "agent_inactive": true,
}

var terminalLaunchers = map[string]bool{"": true, "shell": true, "claude": true, "codex": true, "ide": true}

var sessionKey = regexp.MustCompile(`^[0-9a-f]{12}$`)

// PrepareTerminal ensures the run's tmux session, first opening a launcher
// window (shell, claude, codex) or a desktop IDE when open is set, and
// returns the session to attach to. Nothing is attached here.
func (c *Client) PrepareTerminal(ctx context.Context, runID, open string) (TerminalTarget, error) {
	var target TerminalTarget
	if !runName.MatchString(runID) {
		return target, ErrNotFound
	}
	if !terminalLaunchers[open] {
		return target, &TerminalError{Code: "bad_request", Message: "unknown launcher " + open}
	}
	args := append(c.rigArgs(), "bulletfarm", "terminal", runID)
	if open != "" {
		args = append(args, "--open", open)
	}
	args = append(args, "--json")
	err := c.runJSON(ctx, "gc bulletfarm terminal", &target, args...)
	var up *UpstreamError
	if errors.As(err, &up) && terminalCodes[up.Code] {
		msg, _, _ := strings.Cut(up.Detail, "\n")
		return TerminalTarget{}, &TerminalError{Code: up.Code, Message: msg}
	}
	if err != nil {
		return TerminalTarget{}, err
	}
	if err := target.check(runID, open); err != nil {
		return TerminalTarget{}, asUpstream("gc bulletfarm terminal", err)
	}
	return target, nil
}

func (t TerminalTarget) check(runID, open string) error {
	if t.Run != runID || t.Opened != open || !filepath.IsAbs(t.Worktree) {
		return errors.New("unexpected terminal target")
	}
	if open == "ide" {
		return nil
	}
	key, ok := strings.CutPrefix(t.Session, "bulletfarm-"+runID+"-")
	if !ok || !sessionKey.MatchString(key) || !filepath.IsAbs(t.Tmux) ||
		(t.Socket != "" && !filepath.IsAbs(t.Socket)) || t.Attached < 0 {
		return errors.New("unexpected terminal session")
	}
	return nil
}

func (c *Client) openHostTerminal(ctx context.Context, args ...string) error {
	cmd := append(c.rigArgs(), "bulletfarm")
	_, err := c.Runner.Run(ctx, append(cmd, args...)...)
	var exitErr *gcexec.ExitError
	if errors.As(err, &exitErr) {
		return refused(ErrTerminalUnavailable, "Could not open the terminal", "gc bulletfarm "+args[0], exitErr)
	}
	return err
}
