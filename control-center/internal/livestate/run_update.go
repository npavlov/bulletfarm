package livestate

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ErrRunUpdate is an update from the target branch the pack refused.
var ErrRunUpdate = errors.New("run update unavailable")

// RunUpdateStatus reads how far a run is behind its target branch and what
// its branch allows now. The pack verb fetches the target and asks the forge.
func (c *Client) RunUpdateStatus(ctx context.Context, id string) (apigen.RunUpdateStatus, error) {
	var out apigen.RunUpdateStatus
	err := c.runUpdate(ctx, id, "Could not read the run's branch", &out, "--check")
	if err == nil && (out.RunId != id || !out.ChangeState.Valid()) {
		err = asUpstream("update", errors.New("unexpected update status"))
	}
	return out, err
}

// UpdateRun merges the target branch into a finished run; the gate publishes it.
func (c *Client) UpdateRun(ctx context.Context, id string) (apigen.RunUpdateResult, error) {
	var out apigen.RunUpdateResult
	err := c.runUpdate(gcexec.WithTimeout(ctx, workflowTimeout), id, "Could not update the run", &out)
	if err == nil && (out.RunId != id || !out.Merge.Valid()) {
		err = asUpstream("update", errors.New("unexpected update result"))
	}
	return out, err
}

func (c *Client) runUpdate(ctx context.Context, id, lead string, out any, flags ...string) error {
	const op = "gc bulletfarm update"
	if !runName.MatchString(id) {
		return rejected(ErrRunUpdate, "invalid run ID")
	}
	args := append(c.rigArgs(), "bulletfarm", "update", id)
	err := c.runJSON(ctx, op, out, append(append(args, flags...), "--json")...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && packRefusal(failure.Stderr, "update") {
		return refused(ErrRunUpdate, lead, op, failure)
	}
	return err
}
