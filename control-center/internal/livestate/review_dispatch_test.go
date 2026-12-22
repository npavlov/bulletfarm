package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// A started review names the run every surface opens: the review bead, never
// gc's workflow root. A pack that predates runId still names it as beadId.
func TestDispatchReviewReturnsTheReviewRun(t *testing.T) {
	f := gcexec.NewFake()
	c := &Client{Runner: f}
	ctx := context.Background()
	f.Set("bulletfarm review --json https://github.com/example-org/widgets/pull/7",
		`{"order":"review-widgets","status":"started","changes":[{"number":7,"title":"Add export","url":"https://github.com/example-org/widgets/pull/7","headSha":"abc","runId":"rv-7","workflowId":"wf-7","beadId":"rv-7"}]}`)
	got, err := c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Change: "https://github.com/example-org/widgets/pull/7"})
	if err != nil || got.Status != apigen.ReviewDispatchResultStatusStarted || got.Changes[0].RunId != "rv-7" {
		t.Fatalf("started: %+v %v", got, err)
	}

	f.Set("bulletfarm review --order review-widgets --json 8",
		`{"order":"review-widgets","status":"started","changes":[{"number":8,"title":"Older pack","url":"https://github.com/example-org/widgets/pull/8","headSha":"def","workflowId":"wf-8","beadId":"rv-8"}]}`)
	got, err = c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "8"})
	if err != nil || got.Changes[0].RunId != "rv-8" {
		t.Fatalf("older pack: %+v %v", got, err)
	}
}

// A request that would duplicate a review is skipped with that run named, so
// the panel can open it and offer force only for a finished one.
func TestDispatchReviewNamesTheExistingRun(t *testing.T) {
	f := gcexec.NewFake()
	c := &Client{Runner: f}
	ctx := context.Background()
	f.Set("bulletfarm review --order review-widgets --json 7",
		`{"order":"review-widgets","status":"skipped","reason":"Change #7 at head abc was already reviewed: run rv-7 finished. Use force for another review of the same head.","changes":[],"existing":{"runId":"rv-7","active":false,"headSha":"abc","sameHead":true,"outcome":"pass","finishedAt":"2026-01-02T03:04:05Z"}}`)
	got, err := c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "7"})
	if err != nil || got.Status != apigen.ReviewDispatchResultStatusSkipped || got.Existing == nil {
		t.Fatalf("skipped: %+v %v", got, err)
	}
	if e := got.Existing; e.RunId != "rv-7" || e.Active || !e.SameHead || e.Outcome != "pass" || e.FinishedAt == "" {
		t.Fatalf("existing: %+v", e)
	}

	f.Set("bulletfarm review --order review-widgets --force --json 7",
		`{"order":"review-widgets","status":"started","changes":[{"number":7,"title":"Add export","url":"https://github.com/example-org/widgets/pull/7","headSha":"abc","runId":"rv-9","workflowId":"wf-9","beadId":"rv-9"}]}`)
	got, err = c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "7", Force: true})
	if err != nil || got.Status != apigen.ReviewDispatchResultStatusStarted || got.Changes[0].RunId != "rv-9" || got.Existing != nil {
		t.Fatalf("forced: %+v %v", got, err)
	}

	f.Set("bulletfarm review --order review-widgets --force --full --json 7",
		`{"order":"review-widgets","status":"started","changes":[{"number":7,"title":"Add export","url":"","headSha":"abc","runId":"rv-10"}]}`)
	got, err = c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "7", Force: true, Full: true})
	if err != nil || got.Changes[0].RunId != "rv-10" {
		t.Fatalf("full: %+v %v", got, err)
	}
	if _, err = c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", DryRun: true, Full: true}); !errors.Is(err, ErrReviewTarget) {
		t.Fatalf("full without a change: %v", err)
	}
}

const reviewIntakeRow = `{"id":"rv-7","title":"Code Review example/widgets #7","status":"in_progress","metadata":{"bf.review_watch":"github/github.com/example/widgets","bf.order_name":"review-widgets","bf.forge":"github","bf.host":"github.com","bf.repository":"example/widgets","bf.change_number":7,"bf.head_sha":"abc"}}`

// The ID of a review's workflow root, which earlier versions printed as the
// run, opens the review it belongs to.
func TestReviewWorkflowRootOpensItsReview(t *testing.T) {
	ctx := context.Background()
	list := "--rig demo bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f := gcexec.NewFake()
	f.Set("--rig demo bd show --include-dependents --json --id=wf-7",
		`[{"id":"wf-7","title":"bulletfarm-review","status":"open","issue_type":"task","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-review","gc.var.review_bead":"rv-7"}}]`)
	f.Set(list+"--id rv-7", "["+reviewIntakeRow+"]")
	f.Set(list+"--metadata-field bf.run_id=rv-7", "[]")
	f.Set("--rig demo "+endedReviewsQuery, "[]")
	detail, err := (&Client{Runner: f, Rig: "demo", CityDir: t.TempDir()}).GetRun(ctx, "wf-7")
	if err != nil || detail.Run.Id != "rv-7" || detail.Run.Kind != "review" {
		t.Fatalf("workflow root: %+v %v", detail.Run, err)
	}

	// The lanes workflow names its review as intake_id.
	f.Set("--rig demo bd show --include-dependents --json --id=lanes-7",
		`[{"id":"lanes-7","title":"bulletfarm-review-lanes","status":"open","issue_type":"task","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-review-lanes","gc.var.intake_id":"rv-7"}}]`)
	if detail, err = (&Client{Runner: f, Rig: "demo", CityDir: t.TempDir()}).GetRun(ctx, "lanes-7"); err != nil || detail.Run.Id != "rv-7" {
		t.Fatalf("lanes root: %+v %v", detail.Run, err)
	}

	// Another formula's workflow, or a root that names no review, is no run.
	f.Set("--rig demo bd show --include-dependents --json --id=wf-other",
		`[{"id":"wf-other","title":"other","status":"open","issue_type":"task","metadata":{"gc.kind":"workflow","gc.formula_name":"other","gc.var.review_bead":"rv-7"}}]`)
	if _, err = (&Client{Runner: f, Rig: "demo"}).GetRun(ctx, "wf-other"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unrelated workflow: %v", err)
	}
	f.Set("--rig demo bd show --include-dependents --json --id=wf-stray",
		`[{"id":"wf-stray","title":"bulletfarm-review","status":"open","issue_type":"task","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-review","gc.var.review_bead":"not-a-review"}}]`)
	f.Set(list+"--id not-a-review", `[{"id":"not-a-review","status":"open","metadata":{}}]`)
	if _, err = (&Client{Runner: f, Rig: "demo"}).GetRun(ctx, "wf-stray"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("root naming a non-review: %v", err)
	}
}

// "Order" is the CLI's word; the panel and MCP say "automation" in a skipped
// review's reason as they do in a refusal.
func TestDispatchReviewReasonSaysAutomation(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm review --order review-widgets --dry-run --json",
		`{"order":"review-widgets","status":"skipped","reason":"The order is disabled.","changes":[]}`)
	got, err := (&Client{Runner: f}).DispatchReview(context.Background(), apigen.ReviewDispatchRequest{Order: "review-widgets", DryRun: true})
	if err != nil || got.Reason != "The automation is disabled." {
		t.Fatalf("reason %q %v", got.Reason, err)
	}
}
