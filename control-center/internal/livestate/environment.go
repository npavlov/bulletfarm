package livestate

import (
	"context"
	"encoding/hex"
	"errors"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ErrPreviewUnavailable is a local build the pack refused to start or stop.
var ErrPreviewUnavailable = errors.New("local build unavailable")

func (c *Client) RunEnvironment(ctx context.Context, action, id, scope string) (apigen.RunEnvironment, error) {
	var state apigen.RunEnvironment
	if !runName.MatchString(id) || (action != "start" && action != "status" && action != "stop") {
		return state, asUpstream("preview", errors.New("invalid run or preview action"))
	}
	args := append(c.rigArgs(), "bulletfarm", "env", "--host-runtime", action, id)
	if scope != "" {
		if decoded, err := hex.DecodeString(scope); err != nil || len(decoded) != 32 {
			return state, asUpstream("preview", errors.New("invalid preview scope"))
		}
		args = append(args, "--expect-scope", scope)
	}
	args = append(args, "--json")
	if action == "start" {
		ctx = gcexec.WithTimeout(ctx, time.Minute)
	}
	err := c.runJSON(ctx, "gc bulletfarm env "+action, &state, args...)
	var exit *gcexec.ExitError
	if action == "start" && errors.As(err, &exit) && exit.ExitCode == 1 && packRefusal(exit.Stderr, "env") {
		// The verb said why ("the confirmed profile has no preview
		// configuration"): a fact about the run, not gc being unavailable.
		return state, refused(ErrPreviewUnavailable, "Could not "+action+" the local build", "gc bulletfarm env "+action, exit)
	}
	if err == nil && (state.RunId != id || !state.State.Valid()) {
		return state, asUpstream("preview", errors.New("unexpected preview state"))
	}
	// No build was ever started, or the id is no run: the pack answers both alike.
	if err == nil && action == "status" && state.State == apigen.RunEnvironmentStateStopped && state.Log == "" && state.Message == "" {
		err = c.runExists(ctx, id)
	}
	return state, err
}
