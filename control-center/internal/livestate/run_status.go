package livestate

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

const baseWaitingFor = "Gas City to advance the recorded workflow"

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
	next.LastTransitionAt = firstNonempty(bead.Updated, bead.Closed)
	if run.Status == "closed" {
		// A finished run's last transition is when it finished.
		next.LastTransitionAt = firstNonempty(meta["bf.review_finished_at"], bead.Closed, bead.Updated)
	}
	return next
}

func humanPhase(phase string) string {
	if phase == "" {
		return "Unrecorded state"
	}
	return strings.ToUpper(phase[:1]) + strings.ReplaceAll(phase[1:], "_", " ")
}

// setRunNextAction derives what the run waits for. failure is a failed step
// of one of the run's current workflows, nil when none failed.
func setRunNextAction(detail *apigen.RunDetail, root runBead, related []runBead, failure *apigen.RunFailure) {
	run := detail.Run
	next := recordedNextAction(run, root)
	addRunFailure(&next, run, root.Meta, failure)
	if run.Status != "closed" && next.State != "blocked" {
		for _, gate := range detail.Gates {
			if gate.ControlId == "" {
				continue
			}
			next.State = "waiting"
			next.CurrentStep = "Gate " + gate.Step
			next.WaitingFor = fmt.Sprintf("Verification of %s, attempt %d", gate.Unit, gate.Attempt)
			next.AdvanceBy = "Operator can retry or skip the pending gate; Gas City owns the next transition"
		}
	}
	if run.Status != "closed" && next.State == "active" {
		setActiveOrDependencyAction(&next, related)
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
	if next.State != "blocked" {
		if run.Kind == "feature" {
			next.Resume = failureResume(meta, failure)
		}
		applyFailure(next, failure)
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
	case phase == "blocked" || root.Meta["bf.blocked_unit"] != "":
		unit := root.Meta["bf.blocked_unit"]
		next.State = "blocked"
		next.CurrentStep = "Blocked unit " + unit
		next.WaitingFor = "Resolution of the blocked receipt or failed unit"
		next.AdvanceBy = "Operator: inspect the unit and gate evidence, then request rework"
	case phase == "aborted" || root.Meta["bf.abort_requested"] == "true":
		next.State = "blocked"
		next.CurrentStep = "Run aborted"
		next.WaitingFor = "Nothing; abort was recorded"
		next.AdvanceBy = "Operator can inspect retained work or start another run"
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
		next.AdvanceBy = "Operator: inspect the QA evidence and request feature rework"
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
		} else if outcome == "cancel" {
			next.State = "blocked"
			next.WaitingFor = "Nothing; review cancellation is recorded"
			next.AdvanceBy = "Operator can explicitly dispatch another review"
		} else {
			next.State = "blocked"
			next.WaitingFor = "Resolution of the recorded review failure"
			next.AdvanceBy = "Operator can retry the one-off review or re-enable its order"
		}
		return
	}
	next.CurrentStep = "Code Review workflow"
	next.WaitingFor = "Triage, selected review lanes, final verification, and publication"
	next.AdvanceBy = "Gas City, assigned reviewers, and the publication gate"
}

// setActiveOrDependencyAction names the assignment an agent session holds,
// or what the run waits for when none does. A step is held only by a claimed
// bead with a session assignee; nothing claims agents are working otherwise.
func setActiveOrDependencyAction(next *apigen.RunNextAction, related []runBead) {
	units := map[string]runBead{}
	var held, claimed *runBead
	for i, row := range related {
		if id := row.Meta["bf.unit_id"]; id != "" {
			units[id] = row
		}
		if row.Status != "in_progress" {
			continue
		}
		if row.Assignee != "" && held == nil {
			held = &related[i]
		}
		if claimed == nil {
			claimed = &related[i]
		}
	}
	if row := firstRow(held, claimed); row != nil {
		step := firstNonempty(row.Meta["gc.step_id"], row.Meta["bf.review_phase"], row.Meta["bf.role"], row.Title)
		next.CurrentStep = humanPhase(step)
		if row.Assignee != "" {
			next.Holder = row.Assignee
			next.WaitingFor = "The active assignment's receipt and verification"
			next.AdvanceBy = row.Assignee + "; Gas City confirms the transition"
		} else {
			next.WaitingFor = "An agent session to take the step; none holds it yet"
			next.AdvanceBy = "Gas City routes it to " + firstNonempty(row.Meta["gc.run_target"], "the assigned agent")
		}
		return
	}
	var waiting []string
	for _, row := range related {
		if row.Status == "closed" {
			continue
		}
		if blocked := row.Meta["bf.blocked_by"]; blocked != "" {
			waiting = append(waiting, row.Meta["bf.unit_id"]+" waits for "+blocked)
			continue
		}
		raw := row.Meta["bf.unit_needs"]
		if raw == "" {
			continue
		}
		var needs []string
		if json.Unmarshal([]byte(raw), &needs) != nil {
			continue
		}
		for _, need := range needs {
			if unit, ok := units[need]; ok && unit.Status != "closed" && unit.Meta["bf.phase"] != "passed" {
				waiting = append(waiting, row.Meta["bf.unit_id"]+" waits for "+need)
			}
		}
	}
	if len(waiting) > 0 {
		sort.Strings(waiting)
		next.State = "waiting"
		next.CurrentStep = "Unit dependencies"
		next.WaitingFor = strings.Join(waiting, "; ")
		next.AdvanceBy = "Gas City advances each unit after its recorded dependencies settle"
		return
	}
	if len(related) > 0 && next.WaitingFor == baseWaitingFor {
		next.WaitingFor = "Gas City to start the next step; no agent session holds one"
		next.AdvanceBy = "Gas City"
	}
}

func firstRow(rows ...*runBead) *runBead {
	for _, row := range rows {
		if row != nil {
			return row
		}
	}
	return nil
}
