package livestate

import (
	"fmt"
	"slices"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

const baseWaitingFor = "Gas City to advance the recorded workflow"

// unitDependencies is the step of a run whose open units wait for others.
const unitDependencies = "Unit dependencies"

func baseNextAction(run apigen.Run, meta beadFields, bead runBead) apigen.RunNextAction {
	phase := firstNonempty(meta["bf.phase"], meta["bf.qa_state"], meta["bf.review_outcome"], run.Status)
	next := apigen.RunNextAction{
		State:       "active",
		CurrentStep: humanPhase(phase),
		WaitingFor:  baseWaitingFor,
		AdvanceBy:   "Gas City and the assigned agent",
	}
	if run.Kind == "legacy" {
		next.State = "unavailable"
		next.CurrentStep = "Live run metadata unavailable"
		next.WaitingFor = "Run type and workflow metadata"
		next.AdvanceBy = "Operator: inspect the legacy run in Gas City"
	}
	if run.Status == "closed" {
		next.State = "completed"
		next.WaitingFor = "Nothing; the recorded run is closed"
		next.AdvanceBy = "Operator can inspect the recorded result"
	}
	next.LastTransition = "Recorded state: " + humanPhase(phase)
	if round := abortedRound(meta); round != "" && run.Status == "closed" {
		next.LastTransition = round + "; the run is finished at its published revision"
	}
	next.LastTransitionAt = firstNonempty(bead.Updated, bead.Closed)
	if run.Status == "closed" {
		// A finished run's last transition is when it finished.
		next.LastTransitionAt = firstNonempty(meta["bf.review_finished_at"], bead.Closed, bead.Updated)
	}
	return next
}

// abortedRound names the rework or update that was aborted last on a run that
// is finished again at its published revision (lib/run-round.rb), or "".
func abortedRound(meta beadFields) string {
	if meta["bf.phase"] != "draft" || meta["bf.round_aborted"] == "" {
		return ""
	}
	return humanPhase(meta["bf.round_aborted"]) + " aborted"
}

func humanPhase(phase string) string {
	if phase == "" {
		return "Unrecorded state"
	}
	return strings.ToUpper(phase[:1]) + strings.ReplaceAll(phase[1:], "_", " ")
}

// setRunNextAction derives what the run waits for. failure is a failed step
// of one of the run's current workflows, nil when none failed.
// held are the drained units' steps an agent session holds.
func setRunNextAction(detail *apigen.RunDetail, root runBead, related []runBead, held []heldStep, failure *apigen.RunFailure) {
	run := detail.Run
	next := recordedNextAction(run, root)
	addRunFailure(&next, run, root.Meta, failure)
	addPendingGate(&next, run, root.Meta, firstPendingGate(detail.Gates))
	addUnsettledGate(&next, run, firstUnsettledGate(detail.Gates))
	if run.Status != "closed" && next.State == "active" {
		addActivity(&next, run, related, held)
	}
	detail.NextAction = next
	run.NextAction = next
	detail.Run = run
}

// addRunFailure reports a failed step of a current workflow, unless the run
// already stopped for a recorded reason, with the resume it allows.
func addRunFailure(next *apigen.RunNextAction, run apigen.Run, meta beadFields, failure *apigen.RunFailure) {
	if failure == nil || run.Status == "closed" || next.State == "completed" {
		return
	}
	next.Failure = failure
	if run.Kind == "feature" {
		if resume := failureResume(meta, failure); resume != nil {
			next.Resume = resume
		}
	}
	if next.State != "blocked" && run.Kind == "feature" && meta["bf.phase"] == replanningPhase {
		revisionNotQueued(next, failure)
	} else if next.State != "blocked" && run.Kind == "feature" && notClosed(meta) && next.Resume != nil && !next.Resume.SpendsTokens {
		publishedNotClosed(next, failure)
	} else if next.State != "blocked" {
		applyFailure(next, failure)
	} else if blockedUnit(run, meta) {
		next.AdvanceBy = blockedAdvance(next)
	}
}

// firstPendingGate is the first gate attempt, in recorded order, that waits
// for the operator to retry or skip it.
func firstPendingGate(gates []apigen.RunGate) *apigen.RunGate {
	for i := range gates {
		if gates[i].ControlId != "" {
			gate := gates[i]
			return &gate
		}
	}
	return nil
}

// addPendingGate reports a gate that stopped for the operator's decision:
// the run waits for the operator to retry or skip it. The runs list and the
// run detail both call it, with the gate placeOpenGates found in the
// same recorded facts. A run that already stopped keeps its state;
// a blocked unit's advice then names the gate, since retrying or skipping it
// is what can still continue the workflow.
func addPendingGate(next *apigen.RunNextAction, run apigen.Run, meta beadFields, gate *apigen.RunGate) {
	if gate == nil || run.Status == "closed" || next.State == "completed" || meta["bf.abort_requested"] == "true" {
		return
	}
	next.PendingGate = gate
	if next.State == "blocked" {
		if blockedUnit(run, meta) {
			if gate.Unit != "" && gate.Unit == meta["bf.blocked_unit"] {
				next.Resume = nil // The unit's workflow is still open.
			}
			next.AdvanceBy = blockedAdvance(next)
		}
		return
	}
	next.State = "waiting"
	next.CurrentStep = "Gate decision"
	next.WaitingFor = fmt.Sprintf("Operator decision on the %s, which stopped at attempt %d", gateName(gate), gate.Attempt)
	next.AdvanceBy = "Operator: retry or skip the gate; Gas City owns the next transition"
	next.Holder = ""
}

// addUnsettledGate names the gate that has still to check a finished attempt
// when nothing else is recorded about what the run waits for: a project's full
// checks can take many minutes, with no agent session at work. An assignment a
// session holds, or a unit dependency, replaces it (setActiveOrDependencyAction).
func addUnsettledGate(next *apigen.RunNextAction, run apigen.Run, gate *apigen.RunGate) {
	if gate == nil || run.Kind != "feature" || next.State != "active" || next.WaitingFor != baseWaitingFor {
		return
	}
	next.WaitingFor = fmt.Sprintf("The %s to check attempt %d", gateName(gate), gate.Attempt)
	next.AdvanceBy = "The " + gateName(gate)
}

// gateName is "test gate for unit api", or "integrate gate".
func gateName(gate *apigen.RunGate) string {
	name := gate.Step + " gate"
	if gate.Unit != "" {
		name += " for unit " + gate.Unit
	}
	return name
}

// blockedUnit reports a feature run stopped by a failed unit or a blocked
// receipt (lib/unit-failure.rb records it).
func blockedUnit(run apigen.Run, meta beadFields) bool {
	return run.Kind == "feature" && meta["bf.abort_requested"] != "true" && meta["bf.phase"] != "aborted" &&
		(meta["bf.phase"] == "blocked" || meta["bf.blocked_unit"] != "")
}

// blockedAdvance names what can continue a blocked run, from what works
// now: the resume the run allows, else the pending gate, else abort. Rework
// reopens only a finished, published feature, so it is never the advice for
// an open run.
func blockedAdvance(next *apigen.RunNextAction) string {
	switch {
	case next.Resume != nil:
		return resumeAdvance(next.Resume)
	case next.PendingGate != nil:
		return "Operator: inspect the unit and gate evidence, then retry or skip the pending " + gateName(next.PendingGate)
	default:
		return "Operator: inspect the unit and gate evidence and resolve the cause; resume cannot continue this run, so abort the run and dispatch the spec again"
	}
}

// recordedNextAction derives the next action from the run bead's recorded
// metadata alone. The runs list and the run detail share it, so both name
// the same step; the detail then adds gates and agent assignments.
func recordedNextAction(run apigen.Run, root runBead) apigen.RunNextAction {
	next := baseNextAction(run, root.Meta, root)
	phase := root.Meta["bf.phase"]
	switch {
	case phase == "awaiting_answers":
		next.State = "waiting"
		next.CurrentStep = "Clarifying questions"
		count := root.Meta["bf.questions_count"]
		if count == "" {
			count = "the"
		}
		next.WaitingFor = "Operator answers to " + count + " clarifying questions"
		next.AdvanceBy = "Operator: answer the questions or accept the proposed defaults"
	case phase == "awaiting_approval":
		next.State = "waiting"
		next.CurrentStep = "Design approval"
		next.WaitingFor = "Operator approval of the reviewed design"
		next.AdvanceBy = "Operator: approve the design or send it back"
	case phase == "aborted" || root.Meta["bf.abort_requested"] == "true":
		// Abort ends the run whatever stopped it before: a blocked unit's
		// bf.blocked_unit stays recorded, and nothing can resolve it now.
		next.State = "blocked"
		next.CurrentStep = "Run aborted"
		next.WaitingFor = "Nothing; abort was recorded"
		next.AdvanceBy = "Operator can inspect retained work or start another run"
		if run.Status != "closed" && root.Meta["bf.publishing_head"] != "" {
			// Abort ends a published run as finished, so it first has to read
			// what the interrupted publication left (commands/abort/abort.rb).
			next.WaitingFor = "The abort to read from origin and the forge whether this run had already published its change"
			next.AdvanceBy = "Operator: abort the run again once origin and the forge answer"
		}
	case phase == "blocked" || root.Meta["bf.blocked_unit"] != "":
		unit := root.Meta["bf.blocked_unit"]
		next.State = "blocked"
		next.CurrentStep = "Blocked unit " + unit
		next.WaitingFor = "Resolution of the blocked receipt or failed unit"
		if reason := root.Meta["bf.blocked_reason"]; reason != "" {
			next.WaitingFor += ": " + reason
		}
		next.Resume = unitResume(root.Meta)
		next.AdvanceBy = blockedAdvance(&next)
	case run.Kind == "feature" && run.Status != "closed" && resumeCutOff(root.Meta) != nil:
		next.State = "waiting"
		next.WaitingFor = "Resume to release the gate of the work it handed over"
		next.AdvanceBy = "Resume; if it stopped, resume the run again to finish it"
		next.Resume = resumeCutOff(root.Meta)
	case phase == "updating" && run.Status != "closed":
		// bulletfarm update merged the target branch, or an agent finishes the
		// merge; only the gate that follows publishes it.
		next.CurrentStep = "Updating from " + firstNonempty(root.Meta["bf.target"], "the target branch")
		if root.Meta["bf.verified_head"] != "" {
			next.WaitingFor = "The publication gate's checks of the merged target branch"
			next.AdvanceBy = "Publication gate"
		} else {
			next.WaitingFor = "An agent to resolve the target branch merge"
			next.AdvanceBy = updateAgent(root.Meta)
		}
	case phase == replanningPhase && run.Kind == "feature" && run.Status != "closed":
		// The gate or the send-back queues the Architect right after it wrote
		// this phase, or it stopped on the way. Resume is safe in both: it
		// waits for the run's lock and queues the revision once.
		next.State = "waiting"
		next.WaitingFor = "The Architect's next design revision to be queued"
		next.AdvanceBy = "The design gate or the send-back that decided it; if it stopped, resume the run to queue it"
		next.Resume = unqueuedRevision(root.Meta)
	case run.Kind == "feature" && run.Status != "closed" && notClosed(root.Meta):
		next.State = "waiting"
		next.WaitingFor = "The run to be closed; its change is published at " + root.Meta["bf.pr_url"]
		next.AdvanceBy = "The publication gate; if it stopped, resume the run to close it"
		next.Resume = closePublished()
	case notStarted(run, root.Meta):
		// Dispatch recorded the run and has not cooked its first workflow:
		// either it is still starting it or it stopped. Resume is safe in both.
		next.State = "waiting"
		next.WaitingFor = "Dispatch to start the run's first workflow; none exists yet"
		next.AdvanceBy = "Dispatch; if it stopped, Operator: resume the run to finish starting it, or abort it"
		next.Resume = resumeOffer(apigen.RunResumeResumeStepStart)
	}
	if run.Kind == "qa" {
		setQANextAction(&next, root.Meta)
	}
	if run.Kind == "review" {
		setReviewNextAction(&next, root.Meta)
	}
	return next
}

// updateAgent finishes a target branch merge that did not go through cleanly.
func updateAgent(meta beadFields) string {
	if meta["bf.flow"] == "direct" {
		return "Solo"
	}
	return "Integrator"
}

// notStarted reports a feature run dispatch recorded but did not start, the
// case commands/resume/resume.rb hands back to dispatch.
func notStarted(run apigen.Run, meta beadFields) bool {
	return run.Kind == "feature" && run.Status != "closed" &&
		(meta["bf.phase"] == "preparing" || meta["bf.phase"] == "queuing") &&
		meta["bf.plan_workflow"] == "" && meta["bf.build_workflow"] == ""
}

func setQANextAction(next *apigen.RunNextAction, meta beadFields) {
	state := meta["bf.qa_state"]
	next.CurrentStep = "Manual QA " + humanPhase(state)
	switch state {
	case "preparing":
		next.State = "waiting"
		next.WaitingFor = "The isolated preview and QA workflow to become ready"
		next.AdvanceBy = "Control center QA dispatch; a recorded failure needs operator attention"
	case "running":
		next.State = "active"
		next.WaitingFor = "The Manual QA agent's evidence and report"
		next.AdvanceBy = "Assigned Manual QA agent and its verification gate"
	case "blocked":
		next.State = "blocked"
		next.WaitingFor = firstNonempty(meta["bf.qa_message"], "Recorded QA blockage")
		next.AdvanceBy = "Operator: read the blocking reason and fix it, then start AI Manual QA of the feature again"
	case "done":
		next.State = "completed"
		next.WaitingFor = "Nothing; the QA report is recorded"
		next.AdvanceBy = "Operator can inspect results or send failures to rework"
	case "aborted":
		next.State = "blocked"
		next.WaitingFor = "Nothing; QA abort was recorded"
		next.AdvanceBy = "Operator can start QA again from the finished feature"
	}
}

func setReviewNextAction(next *apigen.RunNextAction, meta beadFields) {
	if outcome := meta["bf.review_outcome"]; outcome != "" {
		next.CurrentStep = "Code Review " + humanPhase(outcome)
		if outcome == "pass" {
			next.State = "completed"
			next.WaitingFor = "Nothing; the review result is recorded"
			next.AdvanceBy = "Operator can inspect verified findings and the reviewed change"
		} else if outcome == "cancel" || outcome == "canceled" {
			next.State = "blocked"
			next.WaitingFor = "Nothing; review cancellation is recorded"
			next.AdvanceBy = "Operator can explicitly dispatch another review"
		} else {
			next.State = "blocked"
			next.WaitingFor = "Nothing; the review failed. The run's gates show what stopped it"
			if reason := meta["bf.review_failure"]; reason != "" {
				next.WaitingFor = "Nothing; the review failed. " + reason
			}
			next.AdvanceBy = "Operator: fix the cause, then request the review again"
		}
		if finished := meta["bf.review_finished_at"]; finished != "" {
			next.LastTransitionAt = finished
		}
		return
	}
	next.CurrentStep = "Code Review workflow"
	next.WaitingFor = "Triage, selected review lanes, final verification, and publication"
	next.AdvanceBy = "Gas City, assigned reviewers, and the publication gate"
}

// addActivity adds who works on what to a run at work. A review or QA run keeps
// its recorded step: the panel and the CLI read how it stands from that name.
func addActivity(next *apigen.RunNextAction, run apigen.Run, related []runBead, held []heldStep) {
	step := next.CurrentStep
	setActiveOrDependencyAction(next, related, held)
	if run.Kind != "feature" {
		next.CurrentStep = step
	}
}

// setActiveOrDependencyAction names who works on what, or what the run waits
// for when no session holds a step. A step is held only by a claimed bead with
// a session assignee; nothing claims agents are working otherwise. held are
// the held steps related does not carry: those of drained units.
func setActiveOrDependencyAction(next *apigen.RunNextAction, related []runBead, held []heldStep) {
	var claimed *runBead
	held = slices.Clone(held)
	for i, row := range related {
		if isHeld(row) {
			held = append(held, heldStep{row: row, unit: row.Meta["bf.unit_id"]})
		} else if row.Status == "in_progress" && claimed == nil {
			claimed = &related[i]
		}
	}
	if held = sortHeld(held); len(held) > 0 {
		describeHeld(next, held)
		return
	}
	if claimed != nil {
		m := claimed.Meta
		next.CurrentStep = humanPhase(firstNonempty(m["gc.step_id"], m["bf.review_phase"], m["bf.role"], claimed.Title))
		next.WaitingFor = "An agent session to take the step; none holds it yet"
		next.AdvanceBy = "Gas City routes it to " + firstNonempty(m["gc.run_target"], "the assigned agent")
		return
	}
	if next.WaitingFor != baseWaitingFor {
		return // a gate at work on one unit says more than the units behind it
	}
	if waiting, needed := unitWaits(related); len(waiting) > 0 {
		next.State = "waiting"
		next.CurrentStep = unitDependencies
		next.WaitingFor = strings.Join(waiting, "; ")
		next.AdvanceBy = "Gas City, when " + strings.Join(needed, ", ") + " is finished"
		return
	}
	if len(related) > 0 {
		next.WaitingFor = "Gas City to start the next step; no agent session holds one"
		next.AdvanceBy = "Gas City"
	}
}
