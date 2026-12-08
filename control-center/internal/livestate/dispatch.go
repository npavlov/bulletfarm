package livestate

import (
	"context"
	"errors"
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
		return result, rejected(ErrDesignAction, "expected full or direct flow")
	}
	if strings.TrimSpace(params.Spec) == "" || strings.HasPrefix(params.Spec, "-") || (mode != "manual" && mode != "automatic") {
		return result, rejected(ErrDesignAction, "expected a spec and manual or automatic mode")
	}
	args := c.rigArgs("bulletfarm", "dispatch", params.Spec, "--mode", mode)
	if params.Flow == apigen.Direct {
		args = append(args, "--flow", "direct")
	}
	if params.Tester != nil && params.Flow != apigen.Direct {
		return result, rejected(ErrDesignAction, "the architect selects testers in full flow")
	}
	if params.Tester != nil && !*params.Tester {
		args = append(args, "--no-tester")
	}
	if params.Questions != "" {
		if !params.Questions.Valid() {
			return result, rejected(ErrDesignAction, "expected ask or assume for clarifying questions")
		}
		args = append(args, "--questions", string(params.Questions))
	}
	args = append(args, "--json")
	ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
	err := c.runJSON(ctx, "gc bulletfarm dispatch", &result, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) && strings.Contains(exit.Stderr, "dispatch:") {
		return result, refused(ErrDesignAction, "Could not start the feature", "gc bulletfarm dispatch", exit)
	}
	if err == nil && (!runName.MatchString(result.RunId) || result.Phase == "") {
		return result, asUpstream("dispatch", errors.New("unexpected run state"))
	}
	return result, err
}

// ResumeRun finishes starting a run that dispatch recorded but could not
// start, from its recorded spec, flow and starting commit.
func (c *Client) ResumeRun(ctx context.Context, id string) (apigen.DesignActionResult, error) {
	var result apigen.DesignActionResult
	if !runName.MatchString(id) {
		return result, rejected(ErrDesignAction, "invalid run ID")
	}
	ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
	err := c.runJSON(ctx, "gc bulletfarm dispatch --resume", &result, c.rigArgs("bulletfarm", "dispatch", "--resume", id, "--json")...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) && strings.Contains(exit.Stderr, "dispatch:") {
		return result, refused(ErrDesignAction, "Could not resume run "+id, "gc bulletfarm dispatch --resume", exit)
	}
	if err == nil && (result.RunId != id || result.Phase == "") {
		return result, asUpstream("dispatch", errors.New("unexpected run state"))
	}
	return result, err
}
