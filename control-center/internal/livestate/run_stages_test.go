package livestate

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// renderStages writes stages as "id=state" or "id=state(detail)" joined by
// spaces, so each table row states the whole stepper at once.
func renderStages(stages []apigen.RunStage) string {
	parts := make([]string, 0, len(stages))
	for _, s := range stages {
		part := s.Id + "=" + string(s.State)
		if s.Detail != "" {
			part += "(" + s.Detail + ")"
		}
		parts = append(parts, part)
	}
	return strings.Join(parts, " ")
}

func boolPtr(v bool) *bool { return &v }

func plannedUnit(id, status string, tester bool, meta beadFields) (apigen.Unit, runBead) {
	m := beadFields{"bf.unit_paths": `["src"]`, "bf.unit_id": id}
	for k, v := range meta {
		m[k] = v
	}
	return apigen.Unit{Id: id, Status: status, ImplementationRole: "backend", Tester: boolPtr(tester)},
		runBead{ID: id, Status: status, Created: "2026-01-02T04:00:00Z", Meta: m}
}

func TestFullFlowStages(t *testing.T) {
	a, aRow := plannedUnit("u-api", "closed", false, nil)
	b, bRow := plannedUnit("u-ui", "open", true, nil)
	bImplemented, bImplementedRow := plannedUnit("u-ui", "open", true, beadFields{"bf.hand_head": "abc"})
	bTested, bTestedRow := plannedUnit("u-ui", "closed", true, beadFields{"bf.hand_head": "abc"})
	noTester, noTesterRow := plannedUnit("u-ui", "closed", false, nil)
	failed, failedRow := plannedUnit("u-ui", "open", true, beadFields{"bf.phase": "failed"})
	manual := beadFields{"bf.flow": "full", "bf.mode": "manual", "bf.questions": "ask", "bf.plan_generation": "1"}
	auto := beadFields{"bf.flow": "full", "bf.mode": "automatic", "bf.questions": "assume", "bf.plan_generation": "1"}
	with := func(base beadFields, kv ...string) beadFields {
		m := beadFields{}
		for k, v := range base {
			m[k] = v
		}
		for i := 0; i+1 < len(kv); i += 2 {
			m[kv[i]] = kv[i+1]
		}
		return m
	}
	tests := []struct {
		name    string
		status  string
		meta    beadFields
		units   []apigen.Unit
		related []runBead
		gates   []apigen.RunGate
		want    string
	}{
		{
			name: "preparing with questions requested",
			meta: with(manual, "bf.phase", "preparing"),
			want: "questions=current(preparing) design=pending design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "automatic queuing skips questions and approval",
			meta: with(auto, "bf.phase", "queuing"),
			want: "questions=skipped(not requested) design=current(revision 1, queuing) design_review=pending approval=skipped(automatic) implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "architect checks the spec before questions are recorded",
			meta: with(manual, "bf.phase", "planning"),
			want: "questions=current design=pending design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "questions wait for the operator",
			meta: with(manual, "bf.phase", "awaiting_answers", "bf.questions_state", "waiting", "bf.questions_count", "3"),
			want: "questions=waiting(3 asked) design=pending design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "answered questions resume planning",
			meta: with(manual, "bf.phase", "planning", "bf.questions_state", "answered", "bf.questions_count", "2"),
			want: "questions=done(2 asked) design=current(revision 1) design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "no questions needed",
			meta: with(manual, "bf.phase", "planning", "bf.questions_state", "none"),
			want: "questions=done(none asked) design=current(revision 1) design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "design review",
			meta: with(manual, "bf.phase", "reviewing", "bf.questions_state", "none"),
			want: "questions=done(none asked) design=done(revision 1) design_review=current approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "replanning after a send-back",
			meta: with(manual, "bf.phase", "replanning", "bf.questions_state", "none", "bf.plan_generation", "2"),
			want: "questions=done(none asked) design=current(revision 2) design_review=pending approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "manual approval waits for the operator",
			meta: with(manual, "bf.phase", "awaiting_approval", "bf.questions_state", "none", "bf.plan_generation", "2"),
			want: "questions=done(none asked) design=done(revision 2) design_review=done approval=waiting implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name: "approved before units start",
			meta: with(manual, "bf.phase", "approved", "bf.questions_state", "none"),
			want: "questions=done(none asked) design=done(revision 1) design_review=done approval=done implement=current test=pending integrate=pending draft=pending",
		},
		{
			name:    "implementing counts units",
			meta:    with(auto, "bf.phase", "implementing"),
			units:   []apigen.Unit{a, b},
			related: []runBead{aRow, bRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=current(1/2 units) test=pending(0/1 units) integrate=pending draft=pending",
		},
		{
			name:    "every unit implemented, testing continues",
			meta:    with(auto, "bf.phase", "implementing"),
			units:   []apigen.Unit{a, bImplemented},
			related: []runBead{aRow, bImplementedRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=done(2/2 units) test=current(0/1 units) integrate=pending draft=pending",
		},
		{
			name:    "every unit passed, integrator merges",
			meta:    with(auto, "bf.phase", "implementing"),
			units:   []apigen.Unit{a, bTested},
			related: []runBead{aRow, bTestedRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=done(2/2 units) test=done(1/1 units) integrate=current draft=pending",
		},
		{
			name:    "no unit has a Tester",
			meta:    with(auto, "bf.phase", "implementing"),
			units:   []apigen.Unit{a, noTester},
			related: []runBead{aRow, noTesterRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=done(2/2 units) test=skipped(no Tester) integrate=current draft=pending",
		},
		{
			name:    "pending gate is named on the current stage",
			meta:    with(auto, "bf.phase", "implementing"),
			units:   []apigen.Unit{a, b},
			related: []runBead{aRow, bRow},
			gates:   []apigen.RunGate{{Step: "verify", Unit: "u-ui", Attempt: 2, ControlId: "iter-2"}},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=current(1/2 units, gate verify, attempt 2) test=pending(0/1 units) integrate=pending draft=pending",
		},
		{
			name:    "failed unit blocks implementation",
			meta:    with(auto, "bf.phase", "blocked", "bf.blocked_unit", "u-ui", "bf.unit_convoy", "conv"),
			units:   []apigen.Unit{a, failed},
			related: []runBead{aRow, failedRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=blocked(1/2 units, unit u-ui failed) test=pending(0/1 units) integrate=pending draft=pending",
		},
		{
			name: "aborted during design review",
			meta: with(manual, "bf.phase", "aborted", "bf.questions_state", "none", "bf.review_workflow", "wf"),
			want: "questions=done(none asked) design=done(revision 1) design_review=failed(aborted) approval=pending implement=pending test=pending integrate=pending draft=pending",
		},
		{
			name:    "draft published",
			status:  "closed",
			meta:    with(auto, "bf.phase", "draft", "bf.pr_number", "42", "bf.pr_url", "https://example.invalid/pr/42"),
			units:   []apigen.Unit{a, noTester},
			related: []runBead{aRow, noTesterRow},
			want:    "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=done(2/2 units) test=skipped(no Tester) integrate=done draft=done(#42)",
		},
		{
			name: "rework of selected units updates the draft",
			meta: with(auto, "bf.phase", "rework_queuing", "bf.pr_number", "42", "bf.rework_units", `["u-ui"]`),
			want: "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) implement=current(rework queued) test=pending integrate=pending draft=pending(update #42)",
		},
		{
			name: "rework without units returns to the Architect",
			meta: with(auto, "bf.phase", "rework_queuing", "bf.plan_generation", "2", "bf.rework_units", "[]"),
			want: "questions=skipped(not requested) design=current(revision 2, rework queued) design_review=pending approval=skipped(automatic) implement=pending test=pending integrate=pending draft=pending",
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			status := firstNonempty(test.status, "open")
			detail := apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: status}, Units: test.units, Gates: test.gates}
			root := runBead{ID: "feature", Status: status, Created: "2026-01-02T03:00:00Z", Closed: "2026-01-03T00:00:00Z", Meta: test.meta}
			stages := runStages(&detail, root, test.related)
			if got := renderStages(stages); got != test.want {
				t.Fatalf("stages\n got: %s\nwant: %s", got, test.want)
			}
		})
	}
}

func TestDirectFlowStages(t *testing.T) {
	base := func(kv ...string) beadFields {
		m := beadFields{"bf.flow": "direct", "bf.mode": "automatic", "bf.questions": "ask", "bf.tester": "true"}
		for i := 0; i+1 < len(kv); i += 2 {
			m[kv[i]] = kv[i+1]
		}
		return m
	}
	tests := []struct {
		name   string
		status string
		meta   beadFields
		want   string
	}{
		{name: "solo checks the spec", meta: base("bf.phase", "implementing"),
			want: "questions=current implement=pending test=pending draft=pending"},
		{name: "questions wait", meta: base("bf.phase", "awaiting_answers", "bf.questions_state", "waiting", "bf.questions_count", "1"),
			want: "questions=waiting(1 asked) implement=pending test=pending draft=pending"},
		{name: "solo implements", meta: base("bf.phase", "implementing", "bf.questions_state", "answered", "bf.questions_count", "1"),
			want: "questions=done(1 asked) implement=current test=pending draft=pending"},
		{name: "tester checks", meta: base("bf.phase", "testing", "bf.questions_state", "none"),
			want: "questions=done(none asked) implement=done test=current draft=pending"},
		{name: "no tester and no questions", meta: base("bf.phase", "implementing", "bf.questions", "assume", "bf.tester", "false"),
			want: "questions=skipped(not requested) implement=current test=skipped(no Tester) draft=pending"},
		{name: "draft", status: "closed", meta: base("bf.phase", "draft", "bf.questions_state", "none", "bf.pr_number", "7"),
			want: "questions=done(none asked) implement=done test=done draft=done(#7)"},
		{name: "aborted after solo passed", meta: base("bf.phase", "aborted", "bf.questions_state", "none", "bf.solo_head", "abc"),
			want: "questions=done(none asked) implement=done test=failed(aborted) draft=pending"},
		{name: "update from the target branch", meta: base("bf.phase", "updating", "bf.questions_state", "none", "bf.pr_number", "7", "bf.target", "main"),
			want: "questions=done(none asked) implement=done test=done draft=current(update #7, updating from main)"},
		{name: "rework", meta: base("bf.phase", "rework_queuing", "bf.questions_state", "none", "bf.pr_number", "7"),
			want: "questions=done(none asked) implement=current(rework queued) test=pending draft=pending(update #7)"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			status := firstNonempty(test.status, "open")
			detail := apigen.RunDetail{Run: apigen.Run{Id: "direct", Kind: "feature", Status: status}}
			stages := runStages(&detail, runBead{ID: "direct", Status: status, Meta: test.meta}, nil)
			if got := renderStages(stages); got != test.want {
				t.Fatalf("stages\n got: %s\nwant: %s", got, test.want)
			}
		})
	}
}

func TestQAStages(t *testing.T) {
	plan := `"plan":[{"id":"s1","criterion":"c1","driver":"browser","action":"a","expected":"e"},{"id":"s2","criterion":"c2","driver":"http","action":"a","expected":"e"}]`
	criteria := `"criteria":[{"scenario_id":"s1","criterion":"c1","result":"pass","action":"a","evidence":"e"},` +
		`{"scenario_id":"s2","criterion":"c2","result":"fail","action":"a","evidence":"e"},` +
		`{"scenario_id":"s3","criterion":"c3","result":"untested","action":"a","evidence":"e"}]`
	tests := []struct {
		name   string
		report string
		meta   beadFields
		want   string
	}{
		{name: "preparing", report: `"state":"preparing"`, want: "plan=current(preparing preview) exercise=pending report=pending"},
		{name: "planning", report: `"state":"running"`, want: "plan=current exercise=pending report=pending"},
		{name: "exercising", report: `"state":"running",` + plan, meta: beadFields{"bf.qa_plan": "plan.json"},
			want: "plan=done(2 scenarios) exercise=current report=pending"},
		{name: "done", report: `"state":"done",` + plan + "," + criteria, meta: beadFields{"bf.qa_plan": "plan.json", "bf.qa_report": "{}"},
			want: "plan=done(2 scenarios) exercise=done report=done(1 passed, 1 failed, 1 untested)"},
		{name: "blocked while exercising", report: `"state":"blocked",` + plan, meta: beadFields{"bf.qa_plan": "plan.json"},
			want: "plan=done(2 scenarios) exercise=blocked(blocked) report=pending"},
		{name: "blocked report", report: `"state":"blocked",` + plan, meta: beadFields{"bf.qa_plan": "plan.json", "bf.qa_report": "{}"},
			want: "plan=done(2 scenarios) exercise=done report=blocked(blocked)"},
		{name: "aborted before a plan", report: `"state":"aborted"`,
			want: "plan=failed(aborted) exercise=pending report=pending"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			var qa apigen.ManualQAReport
			if err := json.Unmarshal([]byte("{"+test.report+"}"), &qa); err != nil {
				t.Fatal(err)
			}
			meta := beadFields{"bf.qa_source": "feature"}
			for k, v := range test.meta {
				meta[k] = v
			}
			detail := apigen.RunDetail{Run: apigen.Run{Id: "qa", Kind: "qa", Status: "open"}, Qa: &qa}
			if got := renderStages(runStages(&detail, runBead{ID: "qa", Meta: meta}, nil)); got != test.want {
				t.Fatalf("stages\n got: %s\nwant: %s", got, test.want)
			}
		})
	}
}

func TestReviewStages(t *testing.T) {
	unit := func(kind, status string) apigen.Unit {
		return apigen.Unit{Id: kind + status, Type: kind, Status: status}
	}
	posted, reportOnly := true, false
	tests := []struct {
		name   string
		units  []apigen.Unit
		meta   beadFields
		posted *bool
		want   string
	}{
		{name: "triage before lanes", want: "lanes=current final_review=pending publish=pending"},
		{name: "lanes running", units: []apigen.Unit{unit("triage", "closed"), unit("lane", "closed"), unit("lane", "in_progress")},
			want: "lanes=current(1/2 lanes) final_review=pending publish=pending"},
		{name: "final review", units: []apigen.Unit{unit("triage", "closed"), unit("lane", "closed"), unit("final", "open")},
			want: "lanes=done(1/1 lanes) final_review=current publish=pending"},
		{name: "published", units: []apigen.Unit{unit("triage", "closed"), unit("lane", "closed"), unit("final", "closed"), unit("publish", "closed")},
			meta: beadFields{"bf.review_outcome": "pass"}, posted: &posted,
			want: "lanes=done(1/1 lanes) final_review=done publish=done(posted)"},
		{name: "report only", meta: beadFields{"bf.review_outcome": "pass"}, posted: &reportOnly,
			want: "lanes=done final_review=done publish=done(report only)"},
		{name: "failed in final review", units: []apigen.Unit{unit("lane", "closed"), unit("final", "open")},
			meta: beadFields{"bf.review_outcome": "fail"},
			want: "lanes=done(1/1 lanes) final_review=failed(failed) publish=pending"},
		{name: "cancelled", meta: beadFields{"bf.review_outcome": "cancel"},
			want: "lanes=failed(cancelled) final_review=pending publish=pending"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			meta := beadFields{"bf.review_watch": "watch"}
			for k, v := range test.meta {
				meta[k] = v
			}
			detail := apigen.RunDetail{Run: apigen.Run{Id: "review", Kind: "review", Status: "open"}, Units: test.units,
				Review: &apigen.ReviewRun{Posted: test.posted}}
			if got := renderStages(runStages(&detail, runBead{ID: "review", Meta: meta}, nil)); got != test.want {
				t.Fatalf("stages\n got: %s\nwant: %s", got, test.want)
			}
		})
	}
}

func TestStagesOmittedForLegacyRuns(t *testing.T) {
	detail := apigen.RunDetail{Run: apigen.Run{Id: "old", Kind: "legacy"}}
	if stages := runStages(&detail, runBead{ID: "old"}, nil); stages != nil {
		t.Fatalf("legacy run got stages %v", stages)
	}
}

func TestStageTimestamps(t *testing.T) {
	a, aRow := plannedUnit("u-api", "open", false, nil)
	detail := apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}, Units: []apigen.Unit{a}}
	root := runBead{ID: "feature", Created: "2026-01-02T03:00:00Z", Meta: beadFields{"bf.flow": "full", "bf.mode": "automatic", "bf.phase": "implementing"}}
	stages := runStages(&detail, root, []runBead{aRow})
	if stages[1].StartedAt != "2026-01-02T03:00:00Z" {
		t.Fatalf("first applicable stage should start with the run: %+v", stages[1])
	}
	if stages[4].StartedAt != "2026-01-02T04:00:00Z" {
		t.Fatalf("implement should start with its first unit: %+v", stages[4])
	}
	root.Status, root.Closed, root.Meta["bf.phase"] = "closed", "2026-01-03T00:00:00Z", "draft"
	detail.Run.Status = "closed"
	stages = runStages(&detail, root, []runBead{aRow})
	if last := stages[len(stages)-1]; last.FinishedAt != "2026-01-03T00:00:00Z" {
		t.Fatalf("draft should finish when the run closed: %+v", last)
	}
}
