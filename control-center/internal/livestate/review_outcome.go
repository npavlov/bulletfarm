package livestate

import (
	"context"
	"fmt"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// settleReviews completes the records of open Code Review intakes whose
// workflow has ended. Only a sweep of the review's automation closes the
// intake and records its outcome, and a disabled or removed automation never
// sweeps, so the outcome is read where Gas City records it: on the closed
// workflow root. The rows then carry what the sweep would record, and every
// reader (list, detail, automation activity) derives the same state from them.
//
// A review whose gate recorded why it stopped the review (bf.review_failure)
// has failed already: no step of it runs again, whatever gc still has to close.
func (c *Client) settleReviews(ctx context.Context, rows []*runBead) error {
	pending := unsettledReviews(rows)
	if len(pending) == 0 {
		return nil
	}
	// One query, whatever the number of reviews: gc stamps every formula input
	// on the workflow root it cooks.
	args := append(c.rigArgs(), "bd", "list", "--all", "--include-ephemeral", "--status", "closed",
		"--has-metadata-key", "gc.var.review_bead", "--brief", "--skip-labels", "--limit", "0", "--json")
	intakes := make([]runBead, 0, len(pending))
	for _, row := range pending {
		intakes = append(intakes, *row)
	}
	if oldest, dated := oldestCreated(intakes); dated {
		args = append(args, "--created-after", oldest.Add(-unitWindow).UTC().Format(time.RFC3339))
	}
	out, err := c.run(ctx, "gc bd list", args...)
	if err != nil {
		return err
	}
	roots, err := decodeRows[runBead](out)
	if err != nil {
		return asUpstream("gc bd list", err)
	}
	settleFrom(pending, roots)
	return nil
}

// unsettledReviews are the open review intakes among rows whose outcome is not
// recorded, by id. One whose gate recorded why it stopped has failed.
func unsettledReviews(rows []*runBead) map[string]*runBead {
	pending := map[string]*runBead{}
	for _, row := range rows {
		meta := row.Meta
		if row.Status == "closed" || meta["bf.review_watch"] == "" || meta["bf.review_outcome"] != "" || meta["bf.abort_requested"] == "true" {
			continue
		}
		if meta["bf.review_failure"] != "" {
			meta["bf.review_outcome"] = "fail"
		}
		pending[row.ID] = row
	}
	return pending
}

// settleFrom records on the pending intakes how their closed workflow roots
// among records ended.
func settleFrom(pending map[string]*runBead, records []runBead) {
	for _, root := range records {
		row := pending[root.Meta["gc.var.review_bead"]]
		if row == nil || root.Status != "closed" || root.Meta["gc.kind"] != "workflow" {
			continue
		}
		outcome := firstNonempty(root.Meta["gc.outcome"], "fail")
		if outcome == "canceled" {
			outcome = "cancel"
		}
		row.Meta["bf.review_outcome"] = outcome
		row.Meta["bf.review_finished_at"] = root.Closed
		row.Meta["bf.workflow_id"] = root.ID
	}
}

// reviewFailed reports a review that ended without a result.
func reviewFailed(meta beadFields) bool {
	switch meta["bf.review_outcome"] {
	case "", "pass", "cancel", "canceled":
		return false
	}
	return true
}

// lostReviewReason names the step that ended a failed review whose gate could
// not record the reason itself (a gate that timed out, or a review started by
// an older pack): the first step of its workflows to fail. Steps after it
// fail only because of it.
func lostReviewReason(stepsOf map[string][]runBead, gates map[string]apigen.RunGate) string {
	var first *failedStep
	for root, steps := range stepsOf {
		for _, row := range steps {
			if row.Meta["gc.kind"] != "ralph" || !failedControl(row) {
				continue
			}
			if step := (failedStep{root: root, row: row}); first == nil || first.later(&step) {
				first = &step
			}
		}
	}
	if first == nil {
		return ""
	}
	failure := runFailure(first, gates)
	return fmt.Sprintf("The %s step failed: %s", failure.Step, strings.TrimPrefix(failure.Error, "code review gate: "))
}
