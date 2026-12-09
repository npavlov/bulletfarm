package livestate

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// readinessTimeout bounds one doctor or preflight run. Preflight reads both
// bead stores and probes the forge as the gates would, which can take tens
// of seconds on a slow network.
const readinessTimeout = 3 * time.Minute

// ReadinessChecks runs `gc bulletfarm doctor --json` or `gc bulletfarm
// preflight --json` and returns its checks. Both verbs exit 1 when a check
// failed and still print their result on stdout ({"ready", "checks": [{"name",
// "ok", "detail", "fix"}]}: "detail" says what is wrong, "fix" how to fix it);
// gc passes that output through unchanged (verified against gc 1.5.1). A
// check without "fix" (a pack older than the field) reads as an empty one,
// and a passed check never carries one. Any other failure, such as exit 2
// for a city that cannot be found, is an UpstreamError.
func (c *Client) ReadinessChecks(ctx context.Context, verb apigen.ReadinessSourceId) (bool, []apigen.ReadinessCheck, error) {
	if !verb.Valid() {
		return false, nil, fmt.Errorf("unknown readiness verb %q", verb)
	}
	op := "gc bulletfarm " + string(verb)
	ctx = gcexec.WithTimeout(ctx, readinessTimeout)
	out, err := c.run(ctx, op, c.rigArgs("bulletfarm", string(verb), "--json")...)
	if err != nil {
		var exit *gcexec.ExitError
		if !errors.As(err, &exit) || exit.ExitCode != 1 || len(bytes.TrimSpace(exit.Stdout)) == 0 {
			return false, nil, err
		}
		out = exit.Stdout
	}
	var result struct {
		Ready  *bool                   `json:"ready"`
		Checks []apigen.ReadinessCheck `json:"checks"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &result); err != nil {
		return false, nil, asUpstream(op, err)
	}
	if result.Ready == nil || result.Checks == nil {
		return false, nil, asUpstream(op, errors.New("missing ready or checks"))
	}
	ready := *result.Ready
	for i, check := range result.Checks {
		if check.Ok {
			result.Checks[i].Fix = ""
		} else {
			ready = false
		}
	}
	return ready, result.Checks, nil
}
