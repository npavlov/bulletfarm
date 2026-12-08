package livestate

import (
	"context"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const forgeError = "final gate unavailable: bulletfarm: forge: BULLETFARM_FORGE_REPO must be owner/name (GitHub) or group[/subgroup]/project (GitLab), got ''"

// gateStderr is what the integrate gate printed: gc's notice, the project
// profile's progress, then the reason it could not publish.
const gateStderr = `gc bd: answering from the rig \"demo\" store\n== services/api\nok  \texample.invalid/demo/api\t1.2s\n` + forgeError + `\n`

// failedIntegrateFake records a full-flow run whose units passed and whose
// integrate step finished failed after three attempts, while bf.phase still
// says implementing. A superseded design review also failed on purpose.
func failedIntegrateFake(phase string) *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("convoy status demo-run --json", `{"schema_version":"1","ok":true,"convoy":{"id":"demo-run","title":"Feature: status filter","status":"open","owned":true},"progress":{"closed":0,"total":0},"children":[]}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id demo-run", `[{"id":"demo-run","status":"open","issue_type":"convoy","updated_at":"2026-01-02T13:48:14Z","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"`+phase+`","bf.questions":"ask","bf.questions_state":"none","bf.questions_count":"0",
		"bf.plan_generation":"2","bf.plan_workflow":"plan-2","bf.review_workflow":"review-2","bf.build_workflow":"build",
		"bf.unit_convoy":"units","bf.design_sha256":"abc","bf.approval_id":"approval"}}]`)
	gate := func(id, attempt string) string {
		return `{"id":"` + id + `-gate","status":"closed","created_at":"2026-01-02T14:0` + attempt + `:00Z","metadata":{"bf.kind":"gate_attempt","bf.run_id":"demo-run","bf.gate_root":"build","bf.gate_step":"integrate","bf.gate_attempt":` + attempt + `,"bf.gate_exit":75,"bf.gate_stdout":"[]","bf.gate_stderr":"` + gateStderr + `"}}`
	}
	iteration := func(id, attempt string) string {
		return `{"id":"` + id + `","status":"closed","assignee":"session-` + attempt + `","metadata":{"bf.run_id":"demo-run","bf.role":"integrator","gc.root_bead_id":"build","gc.logical_bead_id":"integrate-step","gc.step_id":"integrate","gc.attempt":"` + attempt + `"}}`
	}
	control := `{"id":"integrate-step","status":"closed","closed_at":"2026-01-02T14:31:40Z","metadata":{"bf.run_id":"demo-run","gc.kind":"ralph","gc.check_mode":"exec","gc.root_bead_id":"build","gc.step_id":"integrate","gc.outcome":"fail","gc.failed_attempt":"3","gc.max_attempts":"3"}}`
	oldReview := `{"id":"review-1-step","status":"closed","metadata":{"bf.run_id":"demo-run","gc.kind":"ralph","gc.root_bead_id":"review-1","gc.step_id":"review","gc.outcome":"fail","gc.failure_reason":"Design revision requested: tighten the query"}}`
	f.Set(prefix+"--metadata-field bf.run_id=demo-run", `[
		{"id":"unit-a","status":"closed","issue_type":"task","created_at":"2026-01-02T13:47:58Z","metadata":{"bf.run_id":"demo-run","bf.unit_id":"status-filter","bf.unit_paths":"[\"api\"]","bf.implementation_role":"security","bf.tester":"true"}},
		`+iteration("it-1", "1")+`,`+iteration("it-2", "2")+`,`+iteration("it-3", "3")+`,`+control+`,
		`+gate("it-1", "1")+`,`+gate("it-2", "2")+`,`+gate("it-3", "3")+`,`+oldReview+`]`)
	f.Set(prefix+"--metadata-field gc.drain_member_id=unit-a", "[]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=build", `[`+iteration("it-1", "1")+`,`+iteration("it-2", "2")+`,`+iteration("it-3", "3")+`,`+control+`,
		{"id":"finalize","status":"closed","metadata":{"gc.kind":"workflow-finalize","gc.root_bead_id":"build","gc.outcome":"pass"}}]`)
	f.Set(prefix+"--metadata-field gc.root_bead_id=plan-2", `[{"id":"plan-step","status":"closed","metadata":{"gc.kind":"ralph","gc.root_bead_id":"plan-2","gc.step_id":"plan","gc.outcome":"pass"}}]`)
	f.Set(prefix+"--metadata-field gc.root_bead_id=review-2", `[{"id":"review-2-step","status":"closed","metadata":{"gc.kind":"ralph","gc.root_bead_id":"review-2","gc.step_id":"review","gc.outcome":"pass"}}]`)
	f.Set(prefix+"--metadata-field gc.root_bead_id=review-1", `[`+oldReview+`]`)
	return f
}

func TestFailedIntegrateStepIsReportedAsFailed(t *testing.T) {
	d, err := (&Client{Runner: failedIntegrateFake("implementing")}).GetRunProgress(context.Background(), "demo-run")
	if err != nil {
		t.Fatal(err)
	}
	next := d.NextAction
	if next.State != "blocked" || next.CurrentStep != "Integrate failed" || next.Holder != "" {
		t.Fatalf("next action = %+v", next)
	}
	if want := "The integrate step failed after 3 of 3 attempts: " + forgeError; next.WaitingFor != want {
		t.Fatalf("waiting for\n got: %s\nwant: %s", next.WaitingFor, want)
	}
	for _, part := range []string{"Operator", "fix its cause", "abort the run"} {
		if !strings.Contains(next.AdvanceBy, part) {
			t.Fatalf("advance by %q lacks %q", next.AdvanceBy, part)
		}
	}
	f := next.Failure
	if f == nil || f.Step != "integrate" || f.Attempts != 3 || f.MaxAttempts != 3 || f.Error != forgeError || f.GateId != "it-3-gate" || f.FailedAt != "2026-01-02T14:31:40Z" {
		t.Fatalf("failure = %+v", f)
	}
	if d.Run.NextAction != next || next.LastTransitionAt != "2026-01-02T14:31:40Z" {
		t.Fatalf("summary and detail differ: %+v %+v", d.Run.NextAction, next)
	}
	want := "questions=done(none asked) design=done(revision 2) design_review=done approval=done implement=done(1/1 units) test=done(1/1 units) " +
		"integrate=failed(integrate failed after 3 of 3 attempts: " + forgeError + ") draft=pending"
	if got := renderStages(d.Stages); got != want {
		t.Fatalf("stages\n got: %s\nwant: %s", got, want)
	}
	var integrate []apigen.RunGate
	for _, gate := range d.Gates {
		if gate.Step == "integrate" {
			integrate = append(integrate, gate)
		}
	}
	if len(integrate) != 3 || integrate[2].ControlId != "" || integrate[2].Outcome != "error" {
		t.Fatalf("integrate gates = %+v", integrate)
	}
}

func TestFailuresOutsideTheCurrentWorkflowAreIgnored(t *testing.T) {
	// The design review that returned the design fails its own step and the
	// run moves to replanning; the build workflow is not current there either.
	d, err := (&Client{Runner: failedIntegrateFake("replanning")}).GetRunProgress(context.Background(), "demo-run")
	if err != nil {
		t.Fatal(err)
	}
	if d.NextAction.Failure != nil || d.NextAction.State == "blocked" {
		t.Fatalf("superseded failure reported: %+v", d.NextAction)
	}
	for _, stage := range d.Stages {
		if stage.State == stageFailed {
			t.Fatalf("superseded failure on a stage: %s", renderStages(d.Stages))
		}
	}
}

func TestCurrentWorkflowRoots(t *testing.T) {
	meta := beadFields{"bf.plan_workflow": "plan", "bf.review_workflow": "review", "bf.build_workflow": "build", "bf.qa_workflow": "qa", "bf.workflow_id": "lanes"}
	with := func(kv ...string) beadFields {
		m := beadFields{}
		for k, v := range meta {
			m[k] = v
		}
		for i := 0; i+1 < len(kv); i += 2 {
			m[kv[i]] = kv[i+1]
		}
		return m
	}
	tests := []struct {
		name, kind, status string
		meta               beadFields
		want               string
	}{
		{"planning", "feature", "open", with("bf.phase", "planning"), "plan"},
		{"design review", "feature", "open", with("bf.phase", "reviewing"), "review"},
		{"returned design", "feature", "open", with("bf.phase", "replanning"), "plan"},
		{"implementing", "feature", "open", with("bf.phase", "implementing"), "build"},
		{"testing", "feature", "open", with("bf.phase", "testing"), "build"},
		{"awaiting approval", "feature", "open", with("bf.phase", "awaiting_approval"), ""},
		{"rework queued", "feature", "open", with("bf.phase", "rework_queuing"), ""},
		{"published", "feature", "closed", with("bf.phase", "draft"), ""},
		{"aborting", "feature", "open", with("bf.phase", "implementing", "bf.abort_requested", "true"), ""},
		{"qa running", "qa", "open", with("bf.qa_state", "running"), "qa"},
		{"qa done", "qa", "open", with("bf.qa_state", "done"), ""},
		{"review open", "review", "open", meta, "lanes"},
		{"review finished", "review", "open", with("bf.review_outcome", "pass"), ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			roots := currentWorkflowRoots(test.kind, runBead{Status: test.status, Meta: test.meta})
			var got []string
			for root := range roots {
				got = append(got, root)
			}
			if strings.Join(got, ",") != test.want {
				t.Fatalf("roots = %v, want %q", got, test.want)
			}
		})
	}
}

func TestFailedStepNextActionAndStages(t *testing.T) {
	failure := &apigen.RunFailure{Step: "solo", Attempts: 2, Error: "lint: 3 problems", FailedAt: "2026-01-02T05:00:00Z"}
	tests := []struct {
		name    string
		run     apigen.Run
		meta    beadFields
		failure *apigen.RunFailure
		state   apigen.RunNextActionState
		step    string
		waiting string
		stages  string
	}{
		{
			name: "direct flow solo failed", run: apigen.Run{Id: "r", Kind: "feature", Status: "open"},
			meta: beadFields{"bf.flow": "direct", "bf.phase": "implementing", "bf.build_workflow": "build"}, failure: failure,
			state: "blocked", step: "Solo failed", waiting: "The solo step failed after 2 attempts: lint: 3 problems",
			stages: "questions=skipped(not requested) implement=failed(solo failed after 2 attempts: lint: 3 problems) test=skipped(no Tester) draft=pending",
		},
		{
			name: "unit failure keeps the blocked unit", run: apigen.Run{Id: "r", Kind: "feature", Status: "open"},
			meta:    beadFields{"bf.flow": "direct", "bf.phase": "blocked", "bf.blocked_unit": "api"},
			failure: &apigen.RunFailure{Step: "implement", Unit: "api", Attempts: 1, Error: "blocked: missing schema"},
			state:   "blocked", step: "Blocked unit api", waiting: "blocked receipt",
			stages: "questions=skipped(not requested) implement=blocked(unit api failed) test=skipped(no Tester) draft=pending",
		},
		{
			name: "closed run ignores a failure", run: apigen.Run{Id: "r", Kind: "feature", Status: "closed"},
			meta: beadFields{"bf.flow": "direct", "bf.phase": "draft"}, failure: failure,
			state: "completed", step: "Draft", waiting: "Nothing",
			stages: "questions=skipped(not requested) implement=done test=skipped(no Tester) draft=done(opened)",
		},
		{
			name: "no session holds the step", run: apigen.Run{Id: "r", Kind: "feature", Status: "open"},
			meta:  beadFields{"bf.flow": "direct", "bf.phase": "implementing"},
			state: "active", step: "Implementing", waiting: "no agent session holds one",
			stages: "questions=skipped(not requested) implement=current test=skipped(no Tester) draft=pending",
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			detail := apigen.RunDetail{Run: test.run}
			root := runBead{ID: "r", Status: string(test.run.Status), Meta: test.meta}
			related := []runBead{{ID: "step", Status: "closed", Meta: beadFields{"gc.step_id": "solo"}}}
			setRunNextAction(&detail, root, related, test.failure)
			next := detail.NextAction
			if next.State != test.state || next.CurrentStep != test.step || !strings.Contains(next.WaitingFor, test.waiting) {
				t.Fatalf("next action = %+v", next)
			}
			if got := renderStages(runStages(&detail, root, related)); got != test.stages {
				t.Fatalf("stages\n got: %s\nwant: %s", got, test.stages)
			}
		})
	}
}

func TestActiveStepNamesOnlyAHoldingSession(t *testing.T) {
	next := apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, []runBead{{ID: "control", Status: "in_progress", Meta: beadFields{"gc.step_id": "integrate", "gc.run_target": "demo/integrator"}}})
	if next.Holder != "" || !strings.Contains(next.WaitingFor, "none holds it") || !strings.Contains(next.AdvanceBy, "demo/integrator") {
		t.Fatalf("unclaimed step = %+v", next)
	}
	next = apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, []runBead{
		{ID: "control", Status: "in_progress", Meta: beadFields{"gc.step_id": "integrate"}},
		{ID: "work", Status: "in_progress", Assignee: "session-7", Meta: beadFields{"gc.step_id": "integrate"}},
	})
	if next.Holder != "session-7" || next.CurrentStep != "Integrate" || !strings.HasPrefix(next.AdvanceBy, "session-7") {
		t.Fatalf("held step = %+v", next)
	}
}

func TestErrorLine(t *testing.T) {
	tests := []struct{ name, in, want string }{
		{"gc notice skipped", "gc bd: answering from the rig \"demo\" store\n", ""},
		{"last line wins", "running\nFAIL demo 0.2s\n\n", "FAIL demo 0.2s"},
		{"empty", "  \n", ""},
		{"long line cut", strings.Repeat("x", 400), strings.Repeat("x", errorLineLimit-1) + "…"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := errorLine(test.in); got != test.want {
				t.Fatalf("errorLine = %q, want %q", got, test.want)
			}
		})
	}
}
