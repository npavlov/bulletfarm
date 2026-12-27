package livestate

import (
	"context"
	"encoding/json"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// lightRound reports whether the run's current round is a light rework of a
// full run: Solo alone on the run branch (bf.rework_light, which rework.rb
// sets). An update that follows one is an ordinary update.
func lightRound(meta beadFields) bool {
	return meta["bf.flow"] == "full" && meta["bf.rework_light"] == "true" && meta["bf.phase"] != "updating"
}

// criteriaChanges reads the acceptance criteria the operator changed
// (bf.criteria_changes, lib/criteria.rb). A record that cannot be read shows none.
func criteriaChanges(raw string) []apigen.ChangedCriterion {
	var changes []apigen.ChangedCriterion
	if raw == "" || json.Unmarshal([]byte(raw), &changes) != nil {
		return nil
	}
	return changes
}

// reworkFlags are the options rework and review-fixes share, or the problem
// with them.
func reworkFlags(light bool, criteria []apigen.CriterionChange) (flags []string, problem string) {
	if light {
		flags = append(flags, "--light")
	}
	if len(criteria) > 10 {
		return nil, "change at most 10 acceptance criteria in one rework"
	}
	for _, change := range criteria {
		if strings.TrimSpace(change.Original) == "" || strings.TrimSpace(change.Changed) == "" || len(change.Changed) > 2000 {
			return nil, "supply each changed criterion's original and its new text of at most 2000 bytes"
		}
		// The = form keeps a text that starts with a dash from reading as a flag.
		flags = append(flags, "--criterion="+change.Original, "--becomes="+change.Changed)
	}
	return flags, ""
}

// findingID is review-fixes' name for the Nth finding of a review run.
var findingID = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9.-]*:[1-9][0-9]*$`)

// setReviewedFeature names the run that published the change a finished review
// verified findings on, for sending them to its rework. The review opens
// without it when the run cannot be read.
func (c *Client) setReviewedFeature(ctx context.Context, review *apigen.ReviewRun, meta beadFields) {
	if review == nil || review.Verdict == "" || len(review.Findings) == 0 || review.ChangeUrl == "" || meta["bf.change_number"] == "" {
		return
	}
	rows, err := c.runBeads(ctx, "--metadata-field", "bf.pr_number="+meta["bf.change_number"])
	if err != nil {
		return
	}
	for _, row := range rows {
		if runKind(row.Meta) == "feature" && strings.EqualFold(strings.TrimRight(row.Meta["bf.pr_url"], "/"), review.ChangeUrl) {
			review.FeatureRunId, review.FeaturePublishedHead = row.ID, row.Meta["bf.published_head"]
			return
		}
	}
}
