package livestate

import (
	"context"
	"errors"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func (c *Client) RunEnvironment(ctx context.Context, action, id string) (apigen.RunEnvironment, error) {
	var state apigen.RunEnvironment
	if !runName.MatchString(id) || (action != "start" && action != "status" && action != "stop") {
		return state, asUpstream("preview", errors.New("invalid run or preview action"))
	}
	args := append(c.rigArgs(), "bulletfarm", "env", action, id, "--json")
	if action == "start" {
		ctx = gcexec.WithTimeout(ctx, time.Minute)
	}
	err := c.runJSON(ctx, "gc bulletfarm env "+action, &state, args...)
	if err == nil && (state.RunId != id || !state.State.Valid()) {
		return state, asUpstream("preview", errors.New("unexpected preview state"))
	}
	return state, err
}
