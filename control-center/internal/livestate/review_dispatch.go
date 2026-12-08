package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrReviewTarget = errors.New("invalid review request")

// ErrReviewFailed is a review the pack could not start or preview, such as
// the forge refusing a request; the ActionError's message names the cause.
var ErrReviewFailed = errors.New("review failed")

var (
	forgeMissing = regexp.MustCompile(`^not found: [A-Z]+ (\S+)`)
	// repos/<owner>/<name>/pulls/<n> (GitHub), projects/<group%2Fproject>/merge_requests/<n> (GitLab).
	forgeChange     = regexp.MustCompile(`^(?:repos/(.+)/pulls|projects/(.+)/merge_requests)/([0-9]+)(?:[/?]|$)`)
	forgeRepository = regexp.MustCompile(`^(?:repos/([^/?]+/[^/?]+)|projects/([^/?]+))(?:[/?]|$)`)
)

// forgeReason is lib/forge.sh's failure line ("not found: GET
// repos/example-org/widgets/pulls/404 (Not Found)") as a reason a person
// reads, and whether the forge said the target does not exist. It returns
// "" for a line that is not a recognised forge failure.
func forgeReason(line string) (string, bool) {
	m := forgeMissing.FindStringSubmatch(line)
	if m == nil {
		return "", false
	}
	if change := forgeChange.FindStringSubmatch(m[1]); change != nil {
		repository := change[1]
		if repository == "" {
			repository, _ = url.PathUnescape(change[2])
		}
		return fmt.Sprintf("change #%s was not found in %s", change[3], repository), true
	}
	if repo := forgeRepository.FindStringSubmatch(m[1]); repo != nil {
		repository := repo[1]
		if repository == "" {
			repository, _ = url.PathUnescape(repo[2])
		}
		return "the forge has no repository " + repository + " that this account can read", true
	}
	return "the forge has nothing at " + m[1], true
}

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
	lead := "Could not start the review"
	if in.DryRun {
		lead = "Could not preview the review"
	}
	if errors.As(err, &exit) && exit.ExitCode == 2 {
		return result, refused(ErrReviewTarget, lead, op, exit)
	}
	// The sweep stops on a forge failure: a change or repository the forge
	// does not have is the operator's target; anything else is the forge's.
	if errors.As(err, &exit) && exit.ExitCode == 1 && packRefusal(exit.Stderr, "review") {
		problem := refused(ErrReviewFailed, lead, op, exit)
		if action, ok := problem.(*ActionError); ok {
			reason, _ := refusalReason(gcexec.CleanStderr(exit.Stderr))
			if text, missing := forgeReason(reason); text != "" {
				action.Message = sentence(lead + ": " + text)
				if missing {
					action.Kind = ErrReviewTarget
				}
			}
		}
		return result, problem
	}
	if err == nil && (!result.Status.Valid() || result.Changes == nil || result.Order == "") {
		return result, asUpstream(op, errors.New("incomplete review dispatch result"))
	}
	return result, err
}
