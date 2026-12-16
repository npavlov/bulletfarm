package livestate

import (
	"context"
	"errors"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// checksTimeout bounds one read of the forge: a few requests, each retried
// once (lib/change-checks.rb).
const checksTimeout = time.Minute

// RunChecks asks the forge, through the pack verb, for the CI results of the
// revision a feature run published. A forge that does not answer is a result
// with the state unknown, not an error.
func (c *Client) RunChecks(ctx context.Context, id string) (apigen.RunChecks, error) {
	const op = "gc bulletfarm checks"
	if !runName.MatchString(id) {
		return apigen.RunChecks{}, ErrNotFound
	}
	var result apigen.RunChecks
	ctx = gcexec.WithTimeout(ctx, checksTimeout)
	if err := c.runJSON(ctx, op, &result, append(c.rigArgs(), "bulletfarm", "checks", id, "--json")...); err != nil {
		return apigen.RunChecks{}, notFoundOr(err)
	}
	if result.RunId != id || result.ReadAt == "" {
		return apigen.RunChecks{}, asUpstream(op, errors.New("checks response identifies a different run"))
	}
	result.ChecksState = knownChecksState(result.ChecksState)
	if result.Checks == nil {
		result.Checks = []apigen.ChangeCheck{}
	}
	for i := range result.Checks {
		if !result.Checks[i].ChangeCheckState.Valid() {
			result.Checks[i].ChangeCheckState = apigen.CICheckUnknown
		}
	}
	return result, nil
}

// FinishedRunChecks reads one CI state for each of the newest finished
// feature runs, with one forge request for up to twenty of them.
func (c *Client) FinishedRunChecks(ctx context.Context) (apigen.RunChecksList, error) {
	const op = "gc bulletfarm checks"
	var result apigen.RunChecksList
	ctx = gcexec.WithTimeout(ctx, checksTimeout)
	if err := c.runJSON(ctx, op, &result, append(c.rigArgs(), "bulletfarm", "checks", "--json")...); err != nil {
		return apigen.RunChecksList{}, err
	}
	if result.Runs == nil || result.ReadAt == "" {
		return apigen.RunChecksList{}, asUpstream(op, errors.New("missing runs"))
	}
	for i := range result.Runs {
		result.Runs[i].ChecksState = knownChecksState(result.Runs[i].ChecksState)
	}
	return result, nil
}

// knownChecksState never lets a state this build does not know read as good.
func knownChecksState(state apigen.ChecksState) apigen.ChecksState {
	if state.Valid() {
		return state
	}
	return apigen.ChecksUnknown
}
