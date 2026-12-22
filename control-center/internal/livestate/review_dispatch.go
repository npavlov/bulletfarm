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

var (
	changeNumber = regexp.MustCompile(`^[1-9][0-9]*$`)
	// The change URLs `bulletfarm review URL` accepts (commands/review/manual.rb).
	githubPull  = regexp.MustCompile(`^/[^/]+/[^/]+/pull/[1-9][0-9]*/?$`)
	gitlabMerge = regexp.MustCompile(`^/.+/-/merge_requests/[1-9][0-9]*/?$`)
	issuePath   = regexp.MustCompile(`/(?:-/)?issues(?:/|$)`)
)

// reviewWording turns the review verb's refusals, which use the CLI's word
// "order", into the panel's and MCP's word "automation".
var reviewWording = strings.NewReplacer(
	"no order watches this repository", "no Code Review automation watches this repository: create one in Automations, or choose an automation and enter the change number",
	"no review orders in this city", "no Code Review automations in this city: create one in Automations first",
	"a change number requires --order NAME", "a change number needs an automation: choose one, or paste the change's full URL",
	"expected a review order name", "invalid automation name",
	"unknown order ", "no automation named ",
	"The order is disabled.", "The automation is disabled.",
	"The order has reached its parallel review limit.", "The automation has reached its parallel review limit.",
	"expected a GitHub pull request or GitLab merge request URL", "the URL is not a pull or merge request: paste a GitHub pull request URL (…/pull/N) or a GitLab merge request URL (…/-/merge_requests/N)",
)

// changeURLProblem says why a pasted change is not a URL the review verb
// accepts, or "" when it is one. The verb checks again; this answers before gc runs.
func changeURLProblem(change string) string {
	u, err := url.Parse(change)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil {
		return "enter a change number, or paste the pull or merge request's full http(s) URL"
	}
	if githubPull.MatchString(u.Path) || gitlabMerge.MatchString(u.Path) {
		return ""
	}
	if issuePath.MatchString(u.Path) {
		return "the URL names an issue, not a pull or merge request: paste a GitHub pull request URL (…/pull/N) or a GitLab merge request URL (…/-/merge_requests/N)"
	}
	return "the URL is not a pull or merge request: paste a GitHub pull request URL (…/pull/N) or a GitLab merge request URL (…/-/merge_requests/N)"
}

func (c *Client) DispatchReview(ctx context.Context, in apigen.ReviewDispatchRequest) (apigen.ReviewDispatchResult, error) {
	var result apigen.ReviewDispatchResult
	if in.Settings != nil {
		// Unsaved settings are only ever previewed: nothing is started or saved.
		if !in.DryRun || in.Change != "" || in.Force || in.Full {
			return result, rejected(ErrReviewTarget, "settings can only be previewed, without a change, force or full")
		}
		if in.Settings.Repository == "" || !in.Settings.Forge.Valid() {
			return result, rejected(ErrReviewTarget, "choose a forge and repository")
		}
	} else if in.Change == "" && (!in.DryRun || in.Order == "" || in.Force || in.Full) || strings.HasPrefix(in.Change, "-") {
		return result, rejected(ErrReviewTarget, "choose a change, or preview a named automation")
	}
	in.Change = strings.TrimSpace(in.Change)
	if number := strings.TrimPrefix(in.Change, "#"); changeNumber.MatchString(number) {
		in.Change = number // "#12" is change 12, as the panel accepts it
	} else if in.Change != "" {
		if reason := changeURLProblem(in.Change); reason != "" {
			return result, rejected(ErrReviewTarget, reason)
		}
	}
	args := []string{"bulletfarm", "review"}
	if in.Order != "" {
		if !reviewName.MatchString(in.Order) {
			return result, rejected(ErrReviewTarget, "invalid automation name")
		}
		args = append(args, "--order", in.Order)
	}
	if in.Force {
		args = append(args, "--force")
	}
	if in.Full {
		args = append(args, "--full")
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
	ctx = gcexec.WithTimeout(ctx, workflowTimeout)
	err := c.runJSON(ctx, op, &result, args...)
	var exit *gcexec.ExitError
	lead := "Could not start the review"
	if in.DryRun {
		lead = "Could not preview the review"
	}
	if errors.As(err, &exit) && exit.ExitCode == 2 {
		problem := refused(ErrReviewTarget, lead, op, exit)
		if action, ok := problem.(*ActionError); ok {
			// The CLI says "order"; the panel and MCP say "automation". Detail keeps the verb's own words.
			action.Message = reviewWording.Replace(action.Message)
		}
		return result, problem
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
	result.Reason = reviewWording.Replace(result.Reason)
	// The run is the review bead. A pack that predates runId names it beadId;
	// its workflowId is gc's root, which no run view opens.
	for i := range result.Changes {
		if result.Changes[i].RunId == "" {
			result.Changes[i].RunId = result.Changes[i].BeadId
		}
	}
	return result, err
}
