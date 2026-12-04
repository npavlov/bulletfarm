package livestate

import (
	"context"
	"encoding/hex"
	"errors"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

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
	if err == nil && (state.RunId != id || !state.State.Valid()) {
		return state, asUpstream("preview", errors.New("unexpected preview state"))
	}
	return state, err
}
