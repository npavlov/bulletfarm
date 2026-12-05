package livestate

import (
	"context"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestRunDesignAllowsBlankRevisionNote(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm send-back bf-run-1 --json", `{"run_id":"bf-run-1","phase":"replanning","design_path":"/tmp/example/design.md","plan_generation":2}`)
	state, err := (&Client{Runner: f}).RunDesign(context.Background(), "send-back", "bf-run-1", " ", "", nil)
	if err != nil || state.Phase != "replanning" {
		t.Fatalf("blank send-back failed: state=%+v err=%v", state, err)
	}
}

func TestRunDesignPreservesIndependentReviewResult(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm design bf-run-1 --json", `{
		"run_id":"bf-run-1",
		"phase":"awaiting_approval",
		"design_path":"/tmp/example/spec/design.md",
		"plan_generation":2,
		"sha256":"digest",
		"review_workflow":"review-workflow",
		"review_design_sha256":"digest",
		"design_reviewed_sha256":"digest",
		"design_review_verdict":"passed",
		"design_review_summary":"Ownership, dependencies and acceptance criteria passed."
	}`)
	state, err := (&Client{Runner: f}).RunDesign(context.Background(), "read", "bf-run-1", "", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if state.DesignReviewVerdict != "passed" ||
		state.DesignReviewSummary != "Ownership, dependencies and acceptance criteria passed." ||
		state.DesignReviewedSha256 != "digest" {
		t.Fatalf("review result was lost: %+v", state)
	}
}
