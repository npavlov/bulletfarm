package livestate

import (
	"context"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// endedReviewFake records one open review intake, as a disabled automation
// leaves it: no sweep closed it or recorded its outcome. workflow is its
// workflow root when that has ended, steps the workflow's steps.
func endedReviewFake(meta, workflow, steps string) *gcexec.Fake {
	const intake = `{"id":"rv-7","title":"Code Review example/widgets #7","status":"in_progress","issue_type":"task","updated_at":"2026-01-02T13:05:00Z","metadata":{` +
		`"bf.review_watch":"github/github.com/example/widgets","bf.order_name":"review-widgets","bf.forge":"github","bf.host":"github.com",` +
		`"bf.repository":"example/widgets","bf.change_number":7,"bf.head_sha":"abc"`
	row := intake + meta + `}}`
	f := listFake(nil, []string{"rv-7"}, "["+row+"]", "["+row+"]", "")
	f.Set("--rig app "+endedReviewsQuery, "["+workflow+"]")
	f.Set("--rig app bd show --include-dependents --json --id=rv-7", "["+row+"]")
	f.Set("--rig app "+beadList+"--metadata-field bf.run_id=rv-7", "[]")
	f.Set("--rig app "+beadList+"--metadata-field gc.root_bead_id=wf-7", "["+steps+"]")
	f.Set("--rig app "+beadList+"--has-metadata-key bf.order_name", "["+strings.Replace(row, `"updated_at"`, `"created_at":"2026-01-02T12:00:00Z","updated_at"`, 1)+"]")
	f.Set("--rig app "+endedReviewsQuery+" --created-after 2026-01-02T11:00:00Z", "["+workflow+"]")
	return f
}

// A one-off review is over as soon as its workflow ends, whatever its
// automation does: the runs list, the run detail and the automation's activity
// say how it ended, and why it failed.
func TestReviewStateFollowsItsWorkflow(t *testing.T) {
	root := func(outcome string) string {
		return `{"id":"wf-7","status":"closed","closed_at":"2026-01-02T13:25:00Z","metadata":{"gc.kind":"workflow","gc.var.review_bead":"rv-7","gc.outcome":"` + outcome + `"}}`
	}
	const blocked = `,"bf.review_failure":"Triage is blocked: no confirmed profile"`
	const failedSteps = `{"id":"triage","status":"closed","closed_at":"2026-01-02T13:20:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"triage","gc.outcome":"fail","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"fail\",\"reason\":\"code review gate: blocked: no confirmed profile\\ngc bd: answering from the rig \\\"app\\\" store\"}]"}},` +
		`{"id":"final","status":"closed","closed_at":"2026-01-02T13:23:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"final","gc.outcome":"fail","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"fail\",\"reason\":\"code review gate: final review is missing\"}]"}}`
	tests := []struct {
		name, meta, workflow, steps string
		step                        string
		state                       apigen.RunNextActionState
		waiting, reason             string
		outcome                     apigen.AutomationOutcome
	}{
		{"workflow still open", "", "", "", "Code Review workflow", "active", "Triage, selected review lanes", "", apigen.AutomationOutcomeRunning},
		{"passed", `,"bf.posted":true,"bf.verdict":"pass"`, root("pass"), "", "Code Review Pass", "completed", "Nothing; the review result is recorded", "", apigen.AutomationOutcomePassed},
		{"blocked triage", blocked, root("fail"), "", "Code Review Fail", "blocked", "the review failed. Triage is blocked: no confirmed profile", "Triage is blocked: no confirmed profile", apigen.AutomationOutcomeFailed},
		{"stopped by its gate before Gas City closed the workflow", blocked, "", "", "Code Review Fail", "blocked", "the review failed. Triage is blocked", "Triage is blocked: no confirmed profile", apigen.AutomationOutcomeFailed},
		{"failed without a recorded reason", "", root("fail"), failedSteps, "Code Review Fail", "blocked", "the review failed.", "The triage step failed: blocked: no confirmed profile", apigen.AutomationOutcomeFailed},
		{"cancelled in Gas City", "", root("canceled"), "", "Code Review Cancel", "blocked", "Nothing; review cancellation is recorded", "", apigen.AutomationOutcomeCanceled},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			f := endedReviewFake(test.meta, test.workflow, test.steps)
			client := &Client{Runner: f, Rig: "app"}
			runs, err := client.ListRuns(context.Background())
			if err != nil || len(runs) != 1 {
				t.Fatalf("runs = %+v, %v", runs, err)
			}
			detail, err := client.GetRunProgress(context.Background(), "rv-7")
			if err != nil {
				t.Fatal(err)
			}
			for where, next := range map[string]apigen.RunNextAction{"list": runs[0].NextAction, "detail": detail.NextAction} {
				if next.CurrentStep != test.step || next.State != test.state || !strings.Contains(next.WaitingFor, test.waiting) || next.Failure != nil {
					t.Errorf("%s = %+v", where, next)
				}
				if test.workflow != "" && next.LastTransitionAt != "2026-01-02T13:25:00Z" {
					t.Errorf("%s: last transition at %s", where, next.LastTransitionAt)
				}
			}
			if detail.Review.FailureReason != test.reason {
				t.Errorf("failure reason = %q", detail.Review.FailureReason)
			}
			activity, err := client.AutomationRuns(context.Background(), "review")
			if err != nil || len(activity["review-widgets"]) != 1 || activity["review-widgets"][0].Outcome != test.outcome {
				t.Errorf("activity = %+v, %v", activity, err)
			}
		})
	}
}

// A lane whose receipt is written waits for its gate to run. No operator can
// retry or skip a review's gate, so it is never a gate decision.
func TestReviewLaneGateIsNeverADecision(t *testing.T) {
	const steps = `{"id":"security","status":"open","metadata":{"gc.kind":"ralph","gc.check_mode":"exec","gc.step_id":"security","gc.max_attempts":"1"}},` +
		`{"id":"security-1","status":"closed","created_at":"2026-01-02T13:10:00Z","metadata":{"gc.logical_bead_id":"security","gc.step_id":"security","gc.attempt":"1"}}`
	f := endedReviewFake(`,"bf.lane_workflow_id":"lanes-7"`, "", "")
	f.Set("--rig app "+beadList+"--metadata-field gc.root_bead_id=lanes-7", "["+steps+"]")
	detail, err := (&Client{Runner: f, Rig: "app"}).GetRunProgress(context.Background(), "rv-7")
	if err != nil {
		t.Fatal(err)
	}
	if detail.NextAction.PendingGate != nil || detail.NextAction.CurrentStep != "Code Review workflow" {
		t.Fatalf("next action = %+v", detail.NextAction)
	}
	if len(detail.Gates) != 1 || detail.Gates[0].ControlId != "" || detail.Gates[0].Outcome != "" || detail.Gates[0].Status != "pending" {
		t.Fatalf("gates = %+v", detail.Gates)
	}
}

// Every gc command a gate runs prints which store answered; none of it is the
// gate's output.
func TestGateOutputLeavesOutStoreNotices(t *testing.T) {
	const notice = `gc bd: answering from the rig \"app\" store\n`
	f := endedReviewFake(`,"bf.lane_workflow_id":"lanes-7"`, "", "")
	f.Set("--rig app "+beadList+"--metadata-field gc.root_bead_id=lanes-7",
		`[{"id":"tests","status":"closed","closed_at":"2026-01-02T13:20:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"tests","gc.outcome":"pass","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"pass\"}]"}}]`)
	f.Set("--rig app "+beadList+"--metadata-field bf.run_id=rv-7", `[
		{"id":"a-gate","status":"closed","metadata":{"bf.kind":"gate_attempt","bf.gate_root":"lanes-7","bf.gate_step":"tests","bf.gate_attempt":1,"bf.gate_exit":0,"bf.gate_stdout":"12 passed\n","bf.gate_stderr":"`+notice+notice+`"}},
		{"id":"b-gate","status":"closed","metadata":{"bf.kind":"gate_attempt","bf.gate_root":"lanes-7","bf.gate_step":"docs","bf.gate_attempt":1,"bf.gate_exit":1,"bf.gate_stderr":"`+notice+`link is broken\n`+notice+`"}}]`)
	detail, err := (&Client{Runner: f, Rig: "app"}).GetRunProgress(context.Background(), "rv-7")
	if err != nil {
		t.Fatal(err)
	}
	got := map[string][2]string{}
	for _, gate := range detail.Gates {
		got[gate.Step] = [2]string{gate.Stdout, gate.Stderr}
	}
	if got["tests"] != [2]string{"12 passed\n", ""} || got["docs"] != [2]string{"", "link is broken"} {
		t.Fatalf("gate output = %q", got)
	}
}
