package livestate

import (
	"context"
	"errors"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrRework = errors.New("rework unavailable")

func (c *Client) ReworkRun(ctx context.Context, id string, in apigen.ReworkRequest) (apigen.DesignActionResult, error) {
	var result apigen.DesignActionResult
	if !runName.MatchString(id) || strings.TrimSpace(in.Note) == "" || len(in.Note) > 16384 {
		return result, rejected(ErrRework, "supply a run and a note of at most 16 KiB")
	}
	args := append(c.rigArgs(), "bulletfarm", "rework", id, "--note", in.Note)
	seen := map[string]bool{}
	for _, unit := range in.Units {
		if !runName.MatchString(unit) || seen[unit] {
			return result, rejected(ErrRework, "invalid or repeated design unit")
		}
		seen[unit] = true
		args = append(args, "--unit", unit)
	}
	if in.FailingChecks {
		args = append(args, "--failing-checks")
	}
	ctx = gcexec.WithTimeout(ctx, workflowTimeout)
	err := c.runJSON(ctx, "gc bulletfarm rework", &result, append(args, "--json")...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "rework:") {
		return result, refused(ErrRework, "Could not send the run to rework", "gc bulletfarm rework", failure)
	}
	if err == nil && (result.RunId != id || result.Phase == "") {
		err = asUpstream("rework", errors.New("unexpected rework result"))
	}
	return result, err
}
