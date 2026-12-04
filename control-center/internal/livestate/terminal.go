package livestate

import (
	"context"
	"errors"
	"fmt"
	"regexp"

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
	args := []string{}
	if c.Rig != "" {
		args = append(args, "--rig", c.Rig)
	}
	_, err := c.Runner.Run(ctx, append(args, "bulletfarm", "terminal", "--desktop", runID)...)
	var exitErr *gcexec.ExitError
	if errors.As(err, &exitErr) {
		return fmt.Errorf("%w: %s", ErrTerminalUnavailable, exitErr.Stderr)
	}
	return err
}
