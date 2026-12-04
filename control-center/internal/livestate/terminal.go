package livestate

import (
	"context"
	"errors"
	"fmt"
	"regexp"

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
	agent, err := c.findAgent(ctx, id)
	if err == nil && (agent.State != "active" || agent.SessionName == "") {
		err = ErrTerminalUnavailable
	}
	return agent, err
}

func (c *Client) openHostTerminal(ctx context.Context, args ...string) error {
	cmd := append(c.rigArgs(), "bulletfarm")
	_, err := c.Runner.Run(ctx, append(cmd, args...)...)
	var exitErr *gcexec.ExitError
	if errors.As(err, &exitErr) {
		return fmt.Errorf("%w: %s", ErrTerminalUnavailable, exitErr.Stderr)
	}
	return err
}
