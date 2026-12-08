package livestate

import (
	"context"
	"encoding/json"
	"errors"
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
			return result, rejected(ErrReviewTarget, "settings can only be previewed, without a change or force")
		}
		if in.Settings.Repository == "" || !in.Settings.Forge.Valid() {
			return result, rejected(ErrReviewTarget, "choose a forge and repository")
		}
	} else if in.Change == "" && (!in.DryRun || in.Order == "" || in.Force) || strings.HasPrefix(in.Change, "-") {
		return result, rejected(ErrReviewTarget, "choose a change or preview a named order")
	}
	args := []string{"bulletfarm", "review"}
	if in.Order != "" {
		if !reviewName.MatchString(in.Order) {
			return result, rejected(ErrReviewTarget, "invalid order name")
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
		lead := "Could not start the review"
		if in.DryRun {
			lead = "Could not preview the review"
		}
		return result, refused(ErrReviewTarget, lead, op, exit)
	}
	if err == nil && (!result.Status.Valid() || result.Changes == nil || result.Order == "") {
		return result, asUpstream(op, errors.New("incomplete review dispatch result"))
	}
	return result, err
}
