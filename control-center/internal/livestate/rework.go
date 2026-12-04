package livestate

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrRework = errors.New("rework unavailable")

func (c *Client) ReworkRun(ctx context.Context, id string, in apigen.ReworkRequest) (apigen.DesignActionResult, error) {
	var result apigen.DesignActionResult
	if !runName.MatchString(id) || strings.TrimSpace(in.Note) == "" || len(in.Note) > 16384 {
		return result, fmt.Errorf("%w: supply a run and a note of at most 16 KiB", ErrRework)
	}
	args := append(c.rigArgs(), "bulletfarm", "rework", id, "--note", in.Note)
	seen := map[string]bool{}
	for _, unit := range in.Units {
		if !runName.MatchString(unit) || seen[unit] {
			return result, fmt.Errorf("%w: invalid or repeated design unit", ErrRework)
		}
		seen[unit] = true
		args = append(args, "--unit", unit)
	}
	err := c.runJSON(ctx, "gc bulletfarm rework", &result, append(args, "--json")...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "rework:") {
		return result, fmt.Errorf("%w: %s", ErrRework, strings.TrimSpace(failure.Stderr))
	}
	if err == nil && (result.RunId != id || result.Phase == "") {
		err = asUpstream("rework", errors.New("unexpected rework result"))
	}
	return result, err
}
