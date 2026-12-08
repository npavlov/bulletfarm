package livestate

import (
	"context"
	"errors"
	"regexp"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrGateAction = errors.New("gate action unavailable")
var gateID = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,180}$`)

func (c *Client) GateAction(ctx context.Context, run, gate, action, actor, reason string) (apigen.GateActionResult, error) {
	var out apigen.GateActionResult
	if !runName.MatchString(run) || !gateID.MatchString(gate) || actor == "" ||
		(action != "retry" && action != "skip") || (action == "skip" && (strings.TrimSpace(reason) == "" || len(reason) > 2048)) {
		return out, rejected(ErrGateAction, "expected a run, gate and operator; skipping also requires a reason")
	}
	args := append(c.rigArgs(), "bulletfarm", action+"-gate", run, gate, "--operator", actor)
	if action == "skip" {
		args = append(args, "--reason", reason)
	}
	ctx = gcexec.WithTimeout(ctx, 10*time.Minute)
	err := c.runJSON(ctx, "gc bulletfarm "+action+"-gate", &out, append(args, "--json")...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "gate action:") {
		return out, refused(ErrGateAction, "Could not "+action+" the gate", "gc bulletfarm "+action+"-gate", failure)
	}
	if err == nil && (out.GateId != gate || out.RunId != run || out.Action != action || out.Attempt < 1 || out.Outcome == "" || out.Operator == "") {
		err = asUpstream("gate action", errors.New("invalid gate action result"))
	}
	return out, err
}
