package livestate

import (
	"encoding/json"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// A run records the workflow of each of its stages on the run bead. A
// failure counts only in the workflow the run is currently in: a design
// review that returned the design fails its review step on purpose and the
// run moves on to replanning, and earlier generations keep their failed
// steps after they were superseded.
var currentWorkflows = []struct {
	key    string
	phases []string // nil: any phase of a run of that kind
	kind   string
}{
	{"bf.plan_workflow", planPhases, "feature"},
	{"bf.review_workflow", reviewPhases, "feature"},
	{"bf.build_workflow", buildPhases, "feature"},
	{"bf.qa_workflow", nil, "qa"},
	{"bf.workflow_id", nil, "review"},
	{"bf.lane_workflow_id", nil, "review"},
}

// The phases in which a feature run is in its plan, design review and build
// workflow. commands/resume/resume.rb reads them the same way. A run that is
// replanning has no workflow of its own yet: the gate that returned the design
// queues the Architect before its review step closes, so a review that closed
// failed in this phase left the revision unqueued.
var (
	planPhases   = []string{"", "preparing", "queuing", "planning", "awaiting_answers"}
	reviewPhases = []string{"reviewing", replanningPhase}
	buildPhases  = []string{"approved", "implementing", "testing", "integrating", "updating", publishedPhase}
)

// replanningPhase is a run whose next design revision was decided and not
// queued yet (queue_architect in lib/pipeline-plan.rb).
const replanningPhase = "replanning"

// publishedPhase is a run whose publication is recorded. The gate closes the
// run right after it wrote this, so an open run in it was cut off in between.
const publishedPhase = "draft"

// currentWorkflowRoots returns the workflows whose failure stops the run now.
func currentWorkflowRoots(kind string, root runBead) map[string]bool {
	meta := root.Meta
	if root.Status == "closed" || meta["bf.abort_requested"] == "true" || meta["bf.review_outcome"] != "" {
		return nil
	}
	switch meta["bf.qa_state"] {
	case "done", "blocked", "aborted":
		return nil
	}
	roots := map[string]bool{}
	for _, w := range currentWorkflows {
		id := meta[w.key]
		if id == "" || w.kind != kind || (w.phases != nil && !slices.Contains(w.phases, meta["bf.phase"])) {
			continue
		}
		roots[id] = true
	}
	return roots
}

// failedControl reports whether a workflow row is a finished step control or
// workflow root whose outcome is fail. Individual iterations and checks fail
// on their way to a retry; only the logical step's verdict is final.
func failedControl(row runBead) bool {
	switch row.Meta["gc.kind"] {
	case "ralph", "retry", "workflow":
		return row.Status == "closed" && row.Meta["gc.outcome"] == "fail"
	}
	return false
}

type failedStep struct {
	root, unit string
	row        runBead
	// reason is what the step's last attempt recorded when it stopped for a
	// person: a blocked receipt or a halted gate (lib/gate-halt.rb).
	reason string
}

// attemptReasons maps a step control to the reason its last failed attempt
// recorded. gc's own log only says that the attempt "already failed".
func attemptReasons(rows []runBead) map[string]string {
	reasons, latest := map[string]string{}, map[string]int{}
	for _, row := range rows {
		control, reason := row.Meta["gc.logical_bead_id"], row.Meta["gc.failure_reason"]
		attempt, _ := strconv.Atoi(row.Meta["gc.attempt"])
		if control != "" && reason != "" && row.Meta["gc.outcome"] == "fail" && attempt >= latest[control] {
			reasons[control], latest[control] = reason, attempt
		}
	}
	return reasons
}

// later prefers the failure recorded last.
func (f failedStep) later(than *failedStep) bool {
	if than == nil {
		return true
	}
	return firstNonempty(f.row.Closed, f.row.Updated) > firstNonempty(than.row.Closed, than.row.Updated)
}

// runFailure describes a failed step with its attempts and the last gate
// error. gates are keyed root/step/attempt.
func runFailure(step *failedStep, gates map[string]apigen.RunGate) *apigen.RunFailure {
	if step == nil {
		return nil
	}
	m := step.row.Meta
	failure := &apigen.RunFailure{Step: m["gc.step_id"], Unit: step.unit, FailedAt: firstNonempty(step.row.Closed, step.row.Updated)}
	failure.MaxAttempts, _ = strconv.Atoi(m["gc.max_attempts"])
	prefix := step.root + "/" + failure.Step + "/"
	var last apigen.RunGate
	for key, gate := range gates {
		if strings.HasPrefix(key, prefix) && gate.Attempt >= last.Attempt {
			last = gate
		}
	}
	var log []struct{ Reason string }
	if raw := m["gc.attempt_log"]; raw != "" {
		_ = json.Unmarshal([]byte(raw), &log)
	}
	for _, value := range []string{m["gc.failed_attempt"], m["gc.attempt"]} {
		if n, err := strconv.Atoi(value); err == nil && n > 0 {
			failure.Attempts = n
			break
		}
	}
	if failure.Attempts == 0 {
		failure.Attempts = max(len(log), last.Attempt)
	}
	if last.Id != "" {
		failure.GateId = last.Id
	}
	reasons := []string{m["gc.failure_reason"], step.reason, last.Stderr, last.Stdout}
	if len(log) > 0 {
		reasons = append(reasons, log[len(log)-1].Reason)
	}
	for _, text := range reasons {
		if line := errorLine(text); line != "" {
			failure.Error = line
			break
		}
	}
	// The runs list reads no gate output (gates is nil there): it leaves the
	// error to the run detail rather than claim none was recorded.
	if failure.Error == "" && gates != nil {
		failure.Error = "no error output was recorded"
	}
	return failure
}

// addListFailures reports the listed runs whose current workflow has a
// failed step, as run detail, `bulletfarm show` and MCP get_run do. bf.phase
// stays where the run was when a workflow fails, so the list looks for failed
// step controls of the runs' current workflows among their records. Gate
// output is read only by the run detail.
func addListFailures(rows []featureConvoy, byID map[string]apigen.Run, records []runBead) {
	owner := map[string]string{} // current workflow root -> run
	metaOf := map[string]beadFields{}
	for _, row := range rows {
		run, ok := byID[row.ID]
		if !ok || run.Status == "closed" {
			continue
		}
		metaOf[row.ID] = row.Meta
		for root := range currentWorkflowRoots(string(run.Kind), row.runBead) {
			owner[root] = row.ID
		}
	}
	if len(owner) == 0 {
		return
	}
	reasons := attemptReasons(records)
	failed := map[string]*failedStep{}
	for _, row := range records {
		root := row.Meta["gc.root_bead_id"]
		id, ok := owner[root]
		if !ok || !failedControl(row) {
			continue
		}
		if step := (failedStep{root: root, row: row, reason: reasons[row.ID]}); step.later(failed[id]) {
			failed[id] = &step
		}
	}
	for id, step := range failed {
		run := byID[id]
		addRunFailure(&run.NextAction, run, metaOf[id], runFailure(step, nil))
		byID[id] = run
	}
}

const errorLineLimit = 300

// errorLine picks the line of a gate's output that says what failed: checks
// print their verdict last, after progress output and gc's own notices.
func errorLine(text string) string {
	lines := strings.Split(strings.TrimSpace(text), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		line := strings.TrimSpace(lines[i])
		if line == "" || strings.HasPrefix(line, "gc bd: answering from") {
			continue
		}
		if utf8.RuneCountInString(line) > errorLineLimit {
			line = string([]rune(line)[:errorLineLimit-1]) + "…"
		}
		return line
	}
	return ""
}

func failureAttempts(f *apigen.RunFailure) string {
	switch {
	case f.MaxAttempts > 0:
		return fmt.Sprintf("%d of %d attempts", f.Attempts, f.MaxAttempts)
	case f.Attempts == 1:
		return "1 attempt"
	default:
		return fmt.Sprintf("%d attempts", f.Attempts)
	}
}

func failureStep(f *apigen.RunFailure) string {
	step := f.Step
	if f.Unit != "" {
		step += " for unit " + f.Unit
	}
	return step
}

// Resume offers, by what resumeRun does. The pack verb decides from the same
// facts and refuses with the reason when they changed meanwhile.
var resumeOffers = map[apigen.RunResumeResumeStep]apigen.RunResume{
	apigen.RunResumeResumeStepStart:     {SpendsTokens: true, Summary: "Resume finishes starting the run from its recorded spec, flow and starting commit; its agents then start work."},
	apigen.RunResumeResumeStepPublish:   {SpendsTokens: false, Summary: "Resume runs the publication gate again on the verified run branch. No agent works."},
	apigen.RunResumeResumeStepIntegrate: {SpendsTokens: true, Summary: "Resume has the Integrator merge the passed units again."},
	apigen.RunResumeResumeStepUnit:      {SpendsTokens: true, Summary: "Resume continues only the units that stopped and keeps the design and the passed units. A gate checks committed work again before any agent works; the units that wait and the integration follow."},
	apigen.RunResumeResumeStepSolo:      {SpendsTokens: true, Summary: "Resume has Solo's gate check committed work again before any agent works; otherwise, or when the gate refuses it, Solo implements the spec again without asking questions."},
	apigen.RunResumeResumeStepTest:      {SpendsTokens: true, Summary: "Resume has the Tester check the passing Solo revision again."},
	apigen.RunResumeResumeStepMerge:     {SpendsTokens: true, Summary: "Resume has the Integrator, or Solo in a direct run, finish merging the target branch. When you already committed the merge or its repair in the run's worktree, the publication gate checks it and no agent works."},
	apigen.RunResumeResumeStepReplan:    {SpendsTokens: true, Summary: "Resume has the Architect write a new design revision."},
	apigen.RunResumeResumeStepReview:    {SpendsTokens: true, Summary: "Resume has an independent reviewer review the design again."},
}

func resumeOffer(step apigen.RunResumeResumeStep) *apigen.RunResume {
	offer := resumeOffers[step]
	offer.ResumeStep = step
	return &offer
}

// failureResume is what resumeRun does for a failed step of a feature run's
// current workflow, read from the run's recorded facts as
// commands/resume/resume.rb reads them: the phase names the workflow, and a
// verified revision (bf.verified_head, recorded by the role gate once the
// step's agent work passed) means only publication is left. nil: no resume.
func failureResume(meta beadFields, f *apigen.RunFailure) *apigen.RunResume {
	if f == nil || f.Unit != "" || meta["bf.abort_requested"] == "true" {
		return nil
	}
	step := f.Step
	if i := strings.LastIndex(step, "."); i >= 0 {
		step = step[i+1:]
	}
	flow, phase := meta["bf.flow"], meta["bf.phase"]
	switch {
	case slices.Contains(planPhases, phase) && meta["bf.plan_workflow"] != "":
		if flow == "full" {
			return resumeOffer(apigen.RunResumeResumeStepReplan)
		}
	case phase == replanningPhase:
		return unqueuedRevision(meta)
	case notClosed(meta) && meta["bf.verified_head"] == meta["bf.published_head"]:
		return closePublished()
	case slices.Contains(reviewPhases, phase) && correctedSince(meta, "bf.design_answers_revision"):
		return resumeOffer(apigen.RunResumeResumeStepReplan)
	case slices.Contains(reviewPhases, phase):
		return resumeOffer(apigen.RunResumeResumeStepReview)
	case slices.Contains(buildPhases, phase):
		switch {
		case phase == "updating" && meta["bf.verified_head"] != "":
			return resumeOffer(apigen.RunResumeResumeStepPublish)
		case phase == "updating":
			return resumeOffer(apigen.RunResumeResumeStepMerge)
		case meta["bf.verified_head"] != "" && slices.Contains([]string{"integrate", "solo", "test", "publish"}, step):
			return resumeOffer(apigen.RunResumeResumeStepPublish)
		case step == "integrate" && flow == "full" && meta["bf.crew_policy"] == "specialists":
			return resumeOffer(apigen.RunResumeResumeStepIntegrate)
		case (step == "solo" || step == "clarify") && (flow == "direct" || lightRound(meta)):
			return resumeOffer(apigen.RunResumeResumeStepSolo)
		case step == "test" && flow == "direct" && meta["bf.solo_head"] != "" && correctedSince(meta, "bf.solo_answers_revision"):
			return resumeOffer(apigen.RunResumeResumeStepSolo)
		case step == "test" && flow == "direct" && meta["bf.solo_head"] != "":
			return resumeOffer(apigen.RunResumeResumeStepTest)
		}
	}
	return nil
}

// correctedSince reports a correction by the operator that the work recorded
// under key does not follow yet (lib/corrections.rb).
func correctedSince(meta beadFields, key string) bool {
	now, _ := strconv.Atoi(meta["bf.answers_revision"])
	followed, _ := strconv.Atoi(meta[key])
	return followed < now
}

// unqueuedRevision is the resume that queues the Architect's next revision.
func unqueuedRevision(meta beadFields) *apigen.RunResume {
	if meta["bf.flow"] != "full" {
		return nil
	}
	offer := resumeOffer(apigen.RunResumeResumeStepReplan)
	offer.Summary = "Resume queues the design revision that was decided and never reached the Architect, who then writes it."
	return offer
}

// revisionNotQueued reports the hand-over a returned design never got. The
// review itself did its work, so its failed step is not the cause to fix.
func revisionNotQueued(next *apigen.RunNextAction, f *apigen.RunFailure) {
	f.Error = "the review returned the design, but the Architect's next revision was not queued"
	applyFailure(next, f)
	next.CurrentStep = "Design revision not queued"
	next.WaitingFor = "The Architect's next design revision: the review returned the design, and its gate stopped before it queued the Architect"
	next.AdvanceBy = "Operator: read the gate error and fix its cause, then resume the run; resuming queues the revision once"
}

// notClosed reports an open feature run whose publication is recorded.
func notClosed(meta beadFields) bool {
	return meta["bf.phase"] == publishedPhase && meta["bf.published_head"] != "" && meta["bf.pr_url"] != ""
}

// closePublished is the resume that closes a run which published its change.
func closePublished() *apigen.RunResume {
	offer := resumeOffer(apigen.RunResumeResumeStepPublish)
	offer.Summary = "Resume closes the run: its change is already published. No agent works, unless the run's worktree changed since."
	return offer
}

// publishedNotClosed says that only the end of the publication is missing.
func publishedNotClosed(next *apigen.RunNextAction, f *apigen.RunFailure) {
	applyFailure(next, f)
	next.CurrentStep = "Published, not closed"
	next.WaitingFor = "The run to be closed: its change is published, and the gate stopped before it closed the run"
	if f.Error != "" {
		next.WaitingFor += ": " + f.Error
	}
	next.AdvanceBy = "Operator: resume the run to close it; no agent works"
}

// resumeCutOff is the resume that releases the step an interrupted resume
// still holds in the run's current workflow (bf.resume_release), or nil.
func resumeCutOff(meta beadFields) *apigen.RunResume {
	if root := meta["bf.resume_release"]; root == "" || root != meta["bf.build_workflow"] {
		return nil
	}
	if meta["bf.verified_head"] != "" {
		return resumeOffer(apigen.RunResumeResumeStepPublish)
	}
	return resumeOffer(apigen.RunResumeResumeStepSolo)
}

// unitResume is what resumeRun does for a full run stopped by a blocked or
// failed unit (lib/unit-failure.rb), or nil.
func unitResume(meta beadFields) *apigen.RunResume {
	if meta["bf.flow"] != "full" || meta["bf.crew_policy"] != "specialists" || meta["bf.phase"] != "blocked" || meta["bf.blocked_unit"] == "" {
		return nil
	}
	return resumeOffer(apigen.RunResumeResumeStepUnit)
}

// resumeAdvance is the advice for a run `bulletfarm resume` can continue.
func resumeAdvance(resume *apigen.RunResume) string {
	if resume.ResumeStep == apigen.RunResumeResumeStepUnit {
		return "Operator: resolve the cause, then resume the run; resuming keeps the design and the passed units"
	}
	if resume.SpendsTokens {
		return "Operator: read the gate error and fix its cause, then resume the run; resuming runs the step's agent again"
	}
	return "Operator: read the gate error and fix its cause, then resume the run; resuming publishes the verified work with no agent"
}

// applyFailure reports a failed step as the run's next action. The step is
// over: gc schedules no further attempt and a finished workflow cannot be
// reopened, so the operator fixes the cause and resumes the run, which starts
// a new workflow with the remaining work, or aborts it when resume cannot.
func applyFailure(next *apigen.RunNextAction, f *apigen.RunFailure) {
	next.State = "blocked"
	next.CurrentStep = humanPhase(f.Step) + " failed"
	next.WaitingFor = fmt.Sprintf("The %s step failed after %s: %s", failureStep(f), failureAttempts(f), f.Error)
	if f.Error == "" {
		next.WaitingFor = fmt.Sprintf("The %s step failed after %s; the run shows the gate error", failureStep(f), failureAttempts(f))
	}
	next.AdvanceBy = "Operator: read the gate error and fix its cause; no attempt remains, so abort the run and dispatch the spec again"
	if next.Resume != nil {
		next.AdvanceBy = resumeAdvance(next.Resume)
	}
	next.Holder = ""
	next.LastTransition = "Step " + failureStep(f) + " failed"
	if f.FailedAt != "" {
		next.LastTransitionAt = f.FailedAt
	}
}

// failStage marks the stage the run stopped in as failed.
func failStage(stages []apigen.RunStage, f *apigen.RunFailure) {
	for i := range stages {
		if stages[i].State != stageCurrent && stages[i].State != stageWaiting {
			continue
		}
		stages[i].State = stageFailed
		stages[i].Detail = joinDetail(stages[i].Detail,
			fmt.Sprintf("%s failed after %s: %s", failureStep(f), failureAttempts(f), f.Error))
		return
	}
}
