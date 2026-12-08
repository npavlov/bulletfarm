package livestate

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func (c *Client) DispatchRun(ctx context.Context, params apigen.RunDispatch) (apigen.DesignActionResult, error) {
	var result apigen.DesignActionResult
	mode := string(params.Mode)
	if mode == "" {
		mode = "manual"
	}
	if params.Flow != "" && !params.Flow.Valid() {
		return result, fmt.Errorf("%w: expected full or direct flow", ErrDesignAction)
	}
	if strings.TrimSpace(params.Spec) == "" || strings.HasPrefix(params.Spec, "-") || (mode != "manual" && mode != "automatic") {
		return result, fmt.Errorf("%w: expected a spec and manual or automatic mode", ErrDesignAction)
	}
	args := c.rigArgs("bulletfarm", "dispatch", params.Spec, "--mode", mode)
	if params.Flow == apigen.Direct {
		args = append(args, "--flow", "direct")
	}
	if params.Tester != nil && params.Flow != apigen.Direct {
		return result, fmt.Errorf("%w: the architect selects testers in full flow", ErrDesignAction)
	}
	if params.Tester != nil && !*params.Tester {
		args = append(args, "--no-tester")
	}
	if params.Questions != "" {
		if !params.Questions.Valid() {
			return result, fmt.Errorf("%w: expected ask or assume for clarifying questions", ErrDesignAction)
		}
		args = append(args, "--questions", string(params.Questions))
	}
	args = append(args, "--json")
	ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
	err := c.runJSON(ctx, "gc bulletfarm dispatch", &result, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) && strings.Contains(exit.Stderr, "dispatch:") {
		return result, fmt.Errorf("%w: %s", ErrDesignAction, strings.TrimSpace(exit.Stderr))
	}
	if err == nil && (!runName.MatchString(result.RunId) || result.Phase == "") {
		return result, asUpstream("dispatch", errors.New("unexpected run state"))
	}
	return result, err
}
