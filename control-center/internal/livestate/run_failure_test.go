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
func failedIntegrateFake(phase string, extraMeta ...string) *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("convoy status demo-run --json", `{"schema_version":"1","ok":true,"convoy":{"id":"demo-run","title":"Feature: status filter","status":"open","owned":true},"progress":{"closed":0,"total":0},"children":[]}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id demo-run", `[{"id":"demo-run","status":"open","issue_type":"convoy","updated_at":"2026-01-02T13:48:14Z","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"`+phase+`","bf.questions":"ask","bf.questions_state":"none","bf.questions_count":"0",
		"bf.plan_generation":"2","bf.plan_workflow":"plan-2","bf.review_workflow":"review-2","bf.build_workflow":"build",
		"bf.unit_convoy":"units","bf.design_sha256":"abc","bf.approval_id":"approval"`+strings.Join(extraMeta, "")+`}}]`)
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
	// An earlier design review returned the design and failed its own step on
	// purpose; the build workflow is not current while the run is replanning.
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
		{"returned design", "feature", "open", with("bf.phase", "replanning"), "review"},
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
			setRunNextAction(&detail, root, related, nil, test.failure)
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

// A failed step offers the resume the pack verb performs, from the same
// recorded facts; a step it cannot resume keeps the abort advice.
func TestFailedStepOffersResume(t *testing.T) {
	feature := apigen.Run{Id: "r", Kind: "feature", Status: "open"}
	fail := func(step string) *apigen.RunFailure {
		return &apigen.RunFailure{Step: step, Attempts: 3, MaxAttempts: 3, Error: "a gate error"}
	}
	tests := []struct {
		name    string
		run     apigen.Run
		meta    beadFields
		failure *apigen.RunFailure
		want    apigen.RunResumeResumeStep // "" for no offer
		tokens  bool
		advance string
	}{
		{"verified integration publishes again", feature,
			beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.build_workflow": "b", "bf.crew_policy": "specialists", "bf.verified_head": "abc"},
			fail("integrate"), apigen.RunResumeResumeStepPublish, false, "no agent"},
		{"verified Solo publishes again", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "implementing", "bf.build_workflow": "b", "bf.verified_head": "abc"},
			fail("solo"), apigen.RunResumeResumeStepPublish, false, "no agent"},
		{"a failed publication round publishes again", feature,
			beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.build_workflow": "p", "bf.verified_head": "abc"},
			fail("publish"), apigen.RunResumeResumeStepPublish, false, "resume the run"},
		{"unverified integration runs the Integrator", feature,
			beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.build_workflow": "b", "bf.crew_policy": "specialists"},
			fail("integrate"), apigen.RunResumeResumeStepIntegrate, true, "agent again"},
		{"Solo runs again", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "implementing", "bf.build_workflow": "b"},
			fail("bulletfarm-direct.solo"), apigen.RunResumeResumeStepSolo, true, "resume the run"},
		{"the Tester runs again on a passing Solo", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "testing", "bf.build_workflow": "b", "bf.solo_head": "abc"},
			fail("test"), apigen.RunResumeResumeStepTest, true, "resume the run"},
		{"an update whose publication stopped publishes again", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "updating", "bf.build_workflow": "u", "bf.verified_head": "abc"},
			fail("publish"), apigen.RunResumeResumeStepPublish, false, "no agent"},
		{"an update whose merge was refused goes to the agent", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "updating", "bf.build_workflow": "u", "bf.solo_head": "abc"},
			fail("publish"), apigen.RunResumeResumeStepMerge, true, "resume the run"},
		{"planning gets a new revision", feature,
			beadFields{"bf.flow": "full", "bf.phase": "planning", "bf.plan_workflow": "p"},
			fail("plan"), apigen.RunResumeResumeStepReplan, true, "resume the run"},
		{"design review runs again", feature,
			beadFields{"bf.flow": "full", "bf.phase": "reviewing", "bf.review_workflow": "r"},
			fail("review"), apigen.RunResumeResumeStepReview, true, "resume the run"},
		{"a corrected design is revised, not reviewed", feature,
			beadFields{"bf.flow": "full", "bf.phase": "reviewing", "bf.review_workflow": "r", "bf.answers_revision": "2", "bf.design_answers_revision": "1"},
			fail("review"), apigen.RunResumeResumeStepReplan, true, "resume the run"},
		{"a design that follows the correction is reviewed", feature,
			beadFields{"bf.flow": "full", "bf.phase": "reviewing", "bf.review_workflow": "r", "bf.answers_revision": "2", "bf.design_answers_revision": "2"},
			fail("review"), apigen.RunResumeResumeStepReview, true, "resume the run"},
		{"a corrected direct run starts with Solo", feature,
			beadFields{"bf.flow": "direct", "bf.phase": "testing", "bf.build_workflow": "b", "bf.solo_head": "abc", "bf.answers_revision": "1"},
			fail("test"), apigen.RunResumeResumeStepSolo, true, "resume the run"},
		{"a returned design whose revision was not queued", feature,
			beadFields{"bf.flow": "full", "bf.phase": "replanning", "bf.plan_workflow": "p", "bf.review_workflow": "r"},
			fail("review"), apigen.RunResumeResumeStepReplan, true, "queues the revision once"},
		{"a crew-cap run cannot integrate again", feature,
			beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.build_workflow": "b", "bf.max_hands": "2"},
			fail("integrate"), "", false, "abort the run"},
		{"a unit failure is not resumed", feature,
			beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.build_workflow": "b", "bf.verified_head": "abc"},
			&apigen.RunFailure{Step: "implement", Unit: "api", Attempts: 3, Error: "e"}, "", false, "abort the run"},
		{"Code Review is not resumed", apigen.Run{Id: "r", Kind: "review", Status: "open"},
			beadFields{"bf.workflow_id": "w"}, fail("triage"), "", false, ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			detail := apigen.RunDetail{Run: test.run}
			setRunNextAction(&detail, runBead{ID: "r", Status: "open", Meta: test.meta}, nil, nil, test.failure)
			next := detail.NextAction
			if test.want == "" {
				if next.Resume != nil {
					t.Fatalf("unexpected resume %+v", next.Resume)
				}
			} else if next.Resume == nil || next.Resume.ResumeStep != test.want || next.Resume.SpendsTokens != test.tokens || next.Resume.Summary == "" {
				t.Fatalf("resume = %+v, want %s tokens=%v", next.Resume, test.want, test.tokens)
			}
			if !strings.Contains(next.AdvanceBy, test.advance) {
				t.Fatalf("advance by %q lacks %q", next.AdvanceBy, test.advance)
			}
			if detail.Run.NextAction.Resume != next.Resume {
				t.Fatalf("summary and detail differ")
			}
		})
	}
}

// A feature run dispatch recorded but did not start offers Resume; one whose
// first workflow exists, or a finished one, does not.
func TestNotStartedRunOffersResume(t *testing.T) {
	feature := apigen.Run{Id: "r", Kind: "feature", Status: "open"}
	for _, phase := range []string{"preparing", "queuing"} {
		next := recordedNextAction(feature, runBead{ID: "r", Meta: beadFields{"bf.flow": "full", "bf.phase": phase}})
		if next.Resume == nil || next.Resume.ResumeStep != apigen.RunResumeResumeStepStart || !next.Resume.SpendsTokens ||
			next.State != "waiting" || !strings.Contains(next.AdvanceBy, "resume the run") {
			t.Fatalf("%s: %+v", phase, next)
		}
	}
	started := recordedNextAction(feature, runBead{ID: "r", Meta: beadFields{"bf.flow": "full", "bf.phase": "queuing", "bf.plan_workflow": "p"}})
	closed := recordedNextAction(apigen.Run{Id: "r", Kind: "feature", Status: "closed"}, runBead{ID: "r", Meta: beadFields{"bf.phase": "preparing"}})
	aborted := recordedNextAction(feature, runBead{ID: "r", Meta: beadFields{"bf.phase": "preparing", "bf.abort_requested": "true"}})
	for _, next := range []apigen.RunNextAction{started, closed, aborted} {
		if next.Resume != nil {
			t.Fatalf("unexpected resume: %+v", next)
		}
	}
}

// A run between two designs offers to queue the next one: the gate or the
// send-back that decided it may have stopped before it did.
func TestReplanningRunOffersToQueueTheRevision(t *testing.T) {
	feature := apigen.Run{Id: "r", Kind: "feature", Status: "open"}
	meta := beadFields{"bf.flow": "full", "bf.phase": "replanning", "bf.plan_workflow": "p"}
	next := recordedNextAction(feature, runBead{ID: "r", Meta: meta})
	if next.State != "waiting" || next.Resume == nil || next.Resume.ResumeStep != apigen.RunResumeResumeStepReplan ||
		!strings.Contains(next.Resume.Summary, "never reached the Architect") || !strings.Contains(next.AdvanceBy, "resume the run to queue it") {
		t.Fatalf("next action = %+v", next)
	}
	addRunFailure(&next, feature, meta, &apigen.RunFailure{Step: "review", Attempts: 1, MaxAttempts: 1, Error: "Design revision requested: tighten the query"})
	if next.State != "blocked" || next.CurrentStep != "Design revision not queued" || !strings.Contains(next.WaitingFor, "before it queued the Architect") ||
		!strings.Contains(next.Failure.Error, "was not queued") || next.Resume == nil {
		t.Fatalf("next action after the failed hand-over = %+v", next)
	}
	aborted := recordedNextAction(feature, runBead{ID: "r", Meta: beadFields{"bf.flow": "full", "bf.phase": "replanning", "bf.abort_requested": "true"}})
	if aborted.Resume != nil || aborted.State != "blocked" {
		t.Fatalf("aborted run = %+v", aborted)
	}
}

// A gate that stopped after it recorded the publication left an open run whose
// change is published: only closing it is left.
func TestPublishedRunThatWasNotClosedOffersToCloseIt(t *testing.T) {
	feature := apigen.Run{Id: "r", Kind: "feature", Status: "open"}
	meta := beadFields{"bf.flow": "direct", "bf.phase": "draft", "bf.build_workflow": "b", "bf.published_head": "abc", "bf.verified_head": "abc",
		"bf.pr_url": "https://example.invalid/pr/7"}
	next := recordedNextAction(feature, runBead{ID: "r", Meta: meta})
	if next.State != "waiting" || next.Resume == nil || next.Resume.SpendsTokens || !strings.Contains(next.Resume.Summary, "already published") ||
		!strings.Contains(next.WaitingFor, "https://example.invalid/pr/7") {
		t.Fatalf("next action = %+v", next)
	}
	addRunFailure(&next, feature, meta, &apigen.RunFailure{Step: "solo", Attempts: 3, MaxAttempts: 3, Error: "final gate unavailable"})
	if next.State != "blocked" || next.CurrentStep != "Published, not closed" || next.Resume == nil || next.Resume.SpendsTokens ||
		!strings.Contains(next.AdvanceBy, "resume the run to close it") {
		t.Fatalf("next action after the failed gate = %+v", next)
	}
	closed := recordedNextAction(apigen.Run{Id: "r", Kind: "feature", Status: "closed"}, runBead{ID: "r", Status: "closed", Meta: meta})
	if closed.State != "completed" || closed.Resume != nil {
		t.Fatalf("closed run = %+v", closed)
	}
}

// A resume that was cut off before it released the step it holds can be
// repeated; the release of an earlier workflow says nothing.
func TestInterruptedResumeOffersToFinishIt(t *testing.T) {
	feature := apigen.Run{Id: "r", Kind: "feature", Status: "open"}
	meta := beadFields{"bf.flow": "direct", "bf.phase": "implementing", "bf.build_workflow": "b2", "bf.resume_release": "b2"}
	next := recordedNextAction(feature, runBead{ID: "r", Meta: meta})
	if next.State != "waiting" || next.Resume == nil || next.Resume.ResumeStep != apigen.RunResumeResumeStepSolo {
		t.Fatalf("next action = %+v", next)
	}
	meta["bf.verified_head"] = "abc"
	if next = recordedNextAction(feature, runBead{ID: "r", Meta: meta}); next.Resume == nil || next.Resume.SpendsTokens {
		t.Fatalf("publication = %+v", next)
	}
	meta["bf.build_workflow"] = "b3"
	if next = recordedNextAction(feature, runBead{ID: "r", Meta: meta}); next.Resume != nil || next.State != "active" {
		t.Fatalf("later workflow = %+v", next)
	}
}

// An abort that could not read what an interrupted publication left says how
// to finish it.
func TestAbortThatCouldNotReadThePublication(t *testing.T) {
	meta := beadFields{"bf.flow": "direct", "bf.phase": "implementing", "bf.abort_requested": "true", "bf.publishing_head": "abc"}
	next := recordedNextAction(apigen.Run{Id: "r", Kind: "feature", Status: "open"}, runBead{ID: "r", Meta: meta})
	if next.State != "blocked" || !strings.Contains(next.WaitingFor, "already published") || !strings.Contains(next.AdvanceBy, "abort the run again") {
		t.Fatalf("next action = %+v", next)
	}
}

// The runs list and the run detail offer the same resume for a failed step.
func TestListAndDetailAgreeOnResume(t *testing.T) {
	f := failedIntegrateFake("implementing", `,"bf.verified_head":"abc"`)
	detail, err := (&Client{Runner: f}).GetRunProgress(context.Background(), "demo-run")
	if err != nil {
		t.Fatal(err)
	}
	if r := detail.NextAction.Resume; r == nil || r.ResumeStep != apigen.RunResumeResumeStepPublish || r.SpendsTokens {
		t.Fatalf("detail resume = %+v", r)
	}
	f.Set("convoy list --json", `{"ok":true,"convoys":[{"id":"demo-run","status":"open"}]}`)
	f.Set("bd show --include-dependents --json --id=demo-run", `[{"id":"demo-run","status":"open","issue_type":"convoy","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"implementing","bf.plan_workflow":"plan-2","bf.review_workflow":"review-2","bf.build_workflow":"build","bf.verified_head":"abc"}}]`)
	f.Set("bd list --all --include-ephemeral --status closed --metadata-field gc.outcome=fail --brief --limit 0 --json",
		`[{"id":"integrate-step","status":"closed","closed_at":"2026-01-02T14:31:40Z","metadata":{"gc.kind":"ralph","gc.root_bead_id":"build","gc.step_id":"integrate","gc.outcome":"fail","gc.failed_attempt":"3","gc.max_attempts":"3"}}]`)
	runs, _, _, err := (&Client{Runner: f}).addRunMetadata(context.Background(), []apigen.Run{{Id: "demo-run"}}, []byte("[]"))
	if err != nil {
		t.Fatal(err)
	}
	list := runs[0].NextAction
	if list.Resume == nil || *list.Resume != *detail.NextAction.Resume || list.AdvanceBy != detail.NextAction.AdvanceBy {
		t.Fatalf("list %+v\ndetail %+v", list, detail.NextAction)
	}
}

func TestActiveStepNamesOnlyAHoldingSession(t *testing.T) {
	next := apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, []runBead{{ID: "control", Status: "in_progress", Meta: beadFields{"gc.step_id": "integrate", "gc.run_target": "demo/integrator"}}}, nil)
	if next.Holder != "" || !strings.Contains(next.WaitingFor, "none holds it") || !strings.Contains(next.AdvanceBy, "demo/integrator") {
		t.Fatalf("unclaimed step = %+v", next)
	}
	next = apigen.RunNextAction{State: "active", WaitingFor: baseWaitingFor}
	setActiveOrDependencyAction(&next, []runBead{
		{ID: "control", Status: "in_progress", Meta: beadFields{"gc.step_id": "integrate"}},
		{ID: "work", Status: "in_progress", Assignee: "session-7", Meta: beadFields{"gc.step_id": "integrate", "gc.run_target": "demo/bulletfarm.integrator"}},
	}, nil)
	if next.Holder != "session-7" || next.CurrentStep != "Integrate" || next.WaitingFor != "Integrator is merging the units" || !strings.HasPrefix(next.AdvanceBy, "Integrator, session session-7") {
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

// A step that stopped for a person names what its last attempt recorded, not
// gc's note that the attempt had already failed.
func TestFailureNamesTheBlockedReceiptsReason(t *testing.T) {
	control := runBead{ID: "control", Status: "closed", Meta: beadFields{"gc.kind": "ralph", "gc.outcome": "fail", "gc.step_id": "resolve",
		"gc.attempt_log": `[{"reason":"not committed"},{"reason":"attempt subject try-2 already failed"}]`}}
	rows := []runBead{
		{ID: "try-2", Meta: beadFields{"gc.logical_bead_id": "control", "gc.attempt": "2", "gc.outcome": "fail", "gc.failure_reason": "which value is right?"}},
		{ID: "try-1", Meta: beadFields{"gc.logical_bead_id": "control", "gc.attempt": "1", "gc.outcome": "fail", "gc.failure_reason": "an earlier one"}},
		control,
	}
	step := failedStep{root: "w", row: control, reason: attemptReasons(rows)["control"]}
	if got := runFailure(&step, nil).Error; got != "which value is right?" {
		t.Fatalf("error = %q", got)
	}
}
