package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrReviewTarget = errors.New("invalid review request")

func (c *Client) DispatchReview(ctx context.Context, in apigen.ReviewDispatchRequest) (apigen.ReviewDispatchResult, error) {
	var result apigen.ReviewDispatchResult
	if in.Settings != nil {
		// Unsaved settings are only ever previewed: nothing is started or saved.
		if !in.DryRun || in.Change != "" || in.Force {
			return result, fmt.Errorf("%w: settings can only be previewed, without a change or force", ErrReviewTarget)
		}
		if in.Settings.Repository == "" || !in.Settings.Forge.Valid() {
			return result, fmt.Errorf("%w: choose a forge and repository", ErrReviewTarget)
		}
	} else if in.Change == "" && (!in.DryRun || in.Order == "" || in.Force) || strings.HasPrefix(in.Change, "-") {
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
	if in.Settings != nil {
		data, err := json.Marshal(in.Settings)
		if err != nil {
			return result, err
		}
		args = append(args, "--settings", string(data))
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
