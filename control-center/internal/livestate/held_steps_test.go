package livestate

import (
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// A held step reads as who works on what, for every step of the formulas.
func TestHeldStepSentences(t *testing.T) {
	for _, tc := range []struct{ step, target, phase, unit, want string }{
		{"clarify", "app/bulletfarm.architect", "", "", "Architect is checking the spec for questions"},
		{"plan", "app/bulletfarm.architect", "", "", "Architect is writing the design"},
		{"review", "app/bulletfarm.design-reviewer", "", "", "Design reviewer is checking the design"},
		{"implement", "app/bulletfarm.security", "", "checkout-recovery", "Security is writing checkout-recovery"},
		{"test", "app/bulletfarm.tester", "", "checkout-recovery", "Tester is testing checkout-recovery"},
		{"test", "app/bulletfarm.tester", "", "", "Tester is testing the feature"},
		{"integrate", "app/bulletfarm.integrator", "", "", "Integrator is merging the units"},
		{"resolve", "app/bulletfarm.solo", "", "", "Solo is merging the target branch"},
		{"solo", "app/bulletfarm.solo", "", "", "Solo is implementing the spec"},
		{"plan", "app/bulletfarm.qa-planner", "", "qa-plan", "QA planner is planning the scenarios"},
		{"exercise", "app/bulletfarm.manual-qa", "", "qa", "Manual QA is exercising the feature"},
		{"triage", "app/bulletfarm.review-triage", "triage", "triage", "Review triage is choosing the reviewers"},
		{"security", "app/bulletfarm.reviewer-security-strong", "lane", "security", "Security reviewer is checking security"},
		{"migrations-schema", "app/bulletfarm.reviewer", "lane", "migrations-schema", "Reviewer is checking migrations and schema"},
		{"final", "app/bulletfarm.review-final", "final", "final", "Final reviewer is checking the findings"},
		{"implement", "", "", "api", "An agent is writing api"},
		{"polish", "app/bulletfarm.backend", "", "", "Backend is working on polish"},
	} {
		h := heldStep{unit: tc.unit, row: runBead{Meta: beadFields{"gc.step_id": tc.step, "gc.run_target": tc.target, "bf.review_phase": tc.phase}}}
		if got := h.sentence(); got != tc.want {
			t.Errorf("%s by %q = %q, want %q", tc.step, tc.target, got, tc.want)
		}
	}
}

// Several agents at work are all named, in one order, up to a few.
func TestSeveralHeldStepsAreNamed(t *testing.T) {
	step := func(id, unit string) heldStep {
		return heldStep{unit: unit, row: runBead{ID: id, Status: "in_progress", Assignee: "s-" + id,
			Meta: beadFields{"gc.kind": "task", "gc.step_id": "implement", "gc.run_target": "app/bulletfarm.backend"}}}
	}
	next := apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, nil, []heldStep{step("2", "ui"), step("1", "api"), step("1", "api")})
	if next.WaitingFor != "Backend is writing api; Backend is writing ui" || next.Holder != "s-1" ||
		next.AdvanceBy != "Backend, session s-1; Backend, session s-2; Gas City confirms the transition" {
		t.Fatalf("two at work = %+v", next)
	}
	next = apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, nil, []heldStep{step("1", "a"), step("2", "b"), step("3", "c"), step("4", "d"), step("5", "e")})
	if next.WaitingFor != "Backend is writing a; Backend is writing b; Backend is writing c; 2 more at work" {
		t.Fatalf("five at work = %q", next.WaitingFor)
	}
}

// While a unit's gate still checks its work, the run waits for that gate, not
// for the units behind the unit.
func TestAWorkingGateSaysMoreThanTheUnitsBehindIt(t *testing.T) {
	related := []runBead{
		{ID: "one", Status: "open", Meta: beadFields{"bf.unit_id": "api"}},
		{ID: "two", Status: "open", Meta: beadFields{"bf.unit_id": "ui", "bf.unit_needs": `["api"]`}},
	}
	next := apigen.RunNextAction{State: "active", WaitingFor: "The implement gate for unit api to check attempt 1", AdvanceBy: "The implement gate for unit api"}
	setActiveOrDependencyAction(&next, related, nil)
	if next.State != "active" || next.WaitingFor != "The implement gate for unit api to check attempt 1" {
		t.Fatalf("gate at work = %+v", next)
	}
}

// The words for a review's or QA run's state come from its recorded step, so a
// reviewer at work must not replace it.
func TestAHeldStepKeepsAReviewsRecordedStep(t *testing.T) {
	held := []heldStep{{unit: "security", row: runBead{ID: "1", Status: "in_progress", Assignee: "s-1", Meta: beadFields{
		"gc.step_id": "security", "bf.review_phase": "lane", "gc.run_target": "app/bulletfarm.reviewer-security"}}}}
	for _, run := range []apigen.Run{{Kind: "review", Status: "in_progress"}, {Kind: "qa", Status: "in_progress"}} {
		next := apigen.RunNextAction{State: "active", CurrentStep: "Recorded step", WaitingFor: "Recorded"}
		addActivity(&next, run, nil, held)
		if next.CurrentStep != "Recorded step" || next.WaitingFor != "Security reviewer is checking security" || next.Holder != "s-1" {
			t.Errorf("%s = %+v", run.Kind, next)
		}
	}
}
