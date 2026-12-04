package livestate

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrReviewTarget = errors.New("invalid review request")

func (c *Client) DispatchReview(ctx context.Context, in apigen.ReviewDispatchRequest) (apigen.ReviewDispatchResult, error) {
	var result apigen.ReviewDispatchResult
	if in.Change == "" && (!in.DryRun || in.Order == "" || in.Force) || strings.HasPrefix(in.Change, "-") {
		return result, fmt.Errorf("%w: choose a change or preview a named order", ErrReviewTarget)
	}
	args := []string{"bulletfarm", "review"}
	if in.Order != "" {
		if !reviewName.MatchString(in.Order) {
			return result, fmt.Errorf("%w: invalid order name", ErrReviewTarget)
		}
		args = append(args, "--order", in.Order)
	}
	if in.Force {
		args = append(args, "--force")
	}
	if in.DryRun {
		args = append(args, "--dry-run")
	}
	args = append(args, "--json")
	if in.Change != "" {
		args = append(args, in.Change)
	}
	const op = "gc bulletfarm review"
	err := c.runJSON(ctx, op, &result, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 2 {
		return result, fmt.Errorf("%w: %s", ErrReviewTarget, strings.TrimSpace(exit.Stderr))
	}
	if err == nil && (!result.Status.Valid() || result.Changes == nil || result.Order == "") {
		return result, asUpstream(op, errors.New("incomplete review dispatch result"))
	}
	return result, err
}
