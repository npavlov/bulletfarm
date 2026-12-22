package livestate

import (
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestRunNextActionCoversConfirmedStates(t *testing.T) {
	tests := []struct {
		name    string
		detail  apigen.RunDetail
		root    runBead
		related []runBead
		state   apigen.RunNextActionState
		step    string
		waiting string
		advance string
	}{
		{
			name:   "human approval",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Status: "open", Updated: "2026-01-02T03:04:05Z", Meta: beadFields{"bf.phase": "awaiting_approval"}},
			state:  "waiting", step: "Design approval", waiting: "Operator approval", advance: "approve the design",
		},
		{
			name:   "clarifying questions",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Status: "open", Meta: beadFields{"bf.phase": "awaiting_answers", "bf.questions_count": "3"}},
			state:  "waiting", step: "Clarifying questions", waiting: "answers to 3 clarifying questions", advance: "answer the questions",
		},
		{
			name:   "blocked unit",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "blocked", "bf.blocked_unit": "storage"}},
			state:  "blocked", step: "Blocked unit storage", waiting: "blocked receipt", advance: "abort the run and dispatch the spec again",
		},
		{
			name:   "blocked unit with its reason",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root: runBead{ID: "feature", Meta: beadFields{"bf.flow": "full", "bf.crew_policy": "specialists", "bf.phase": "blocked",
				"bf.blocked_unit": "storage", "bf.blocked_reason": "No test data."}},
			state: "blocked", step: "Blocked unit storage", waiting: "failed unit: No test data.", advance: "then resume the run",
		},
		{
			name:   "pending gate",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}, Gates: []apigen.RunGate{{Step: "test", Unit: "storage", Attempt: 2, ControlId: "iteration-2"}}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			state:  "waiting", step: "Gate decision", waiting: "test gate for unit storage, which stopped at attempt 2", advance: "retry or skip the gate",
		},
		{
			name:    "active execution",
			detail:  apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "in_progress"}},
			root:    runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			related: []runBead{{ID: "work", Status: "in_progress", Assignee: "session-1", Meta: beadFields{"gc.step_id": "implement"}}},
			state:   "active", step: "Implement", waiting: "An agent is writing a unit", advance: "session-1",
		},
		{
			name:   "update checked by the gate",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "updating", "bf.target": "main", "bf.verified_head": "abc"}},
			state:  "active", step: "Updating from main", waiting: "publication gate's checks", advance: "Publication gate",
		},
		{
			name:   "update with a conflict",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "updating", "bf.target": "main", "bf.flow": "direct"}},
			state:  "active", step: "Updating from main", waiting: "resolve the target branch merge", advance: "Solo",
		},
		{
			name:   "declared dependency wait",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			related: []runBead{
				{ID: "one", Status: "open", Meta: beadFields{"bf.unit_id": "api"}},
				{ID: "two", Status: "open", Meta: beadFields{"bf.unit_id": "ui", "bf.unit_needs": `["api"]`}},
			},
			state: "waiting", step: "Unit dependencies", waiting: "ui waits for api", advance: "when api is finished",
		},
		{
			name:   "closed completed",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "closed"}},
			root:   runBead{ID: "feature", Status: "closed", Closed: "2026-01-03T00:00:00Z", Meta: beadFields{"bf.phase": "draft"}},
			state:  "completed", step: "Draft", waiting: "Nothing", advance: "inspect",
		},
		{
			name:   "unavailable legacy metadata",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "old", Kind: "legacy", Status: "open"}},
			root:   runBead{ID: "old", Status: "open"},
			state:  "unavailable", step: "Live run metadata unavailable", waiting: "workflow metadata", advance: "Gas City",
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			setRunNextAction(&test.detail, test.root, test.related, nil, nil)
			next := test.detail.NextAction
			if next.State != test.state || next.CurrentStep != test.step {
				t.Fatalf("next action = %+v", next)
			}
			if !contains(next.WaitingFor, test.waiting) || !contains(next.AdvanceBy, test.advance) {
				t.Fatalf("next action = %+v", next)
			}
			if test.detail.Run.NextAction != next {
				t.Fatalf("summary and detail differ: %+v %+v", test.detail.Run.NextAction, next)
			}
		})
	}
}

func contains(text, part string) bool {
	return len(part) == 0 || len(text) >= len(part) && strings.Contains(text, part)
}

// A blocked run is advised what can continue it now: the resume it allows,
// else retrying or skipping its pending gate, else abort. Rework reopens only
// a finished, published feature, so it is never the advice for an open run.
func TestBlockedRunAdvice(t *testing.T) {
	feature := apigen.Run{Id: "feature", Kind: "feature", Status: "open"}
	blocked := beadFields{"bf.flow": "full", "bf.phase": "blocked", "bf.blocked_unit": "storage", "bf.build_workflow": "build"}
	specialists := beadFields{"bf.flow": "full", "bf.crew_policy": "specialists", "bf.phase": "blocked", "bf.blocked_unit": "storage", "bf.build_workflow": "build"}
	pending := []apigen.RunGate{{Id: "it-2", Step: "test", Unit: "search", Attempt: 2, Status: "closed", ControlId: "it-2"}}
	tests := []struct {
		name     string
		meta     beadFields
		gates    []apigen.RunGate
		failure  *apigen.RunFailure
		advance  string
		resume   apigen.RunResumeResumeStep
		gateStep string
	}{
		{name: "failed unit, nothing to retry", meta: blocked,
			failure: &apigen.RunFailure{Step: "implement", Unit: "storage", Attempts: 3, Error: "tests failed"},
			advance: "resume cannot continue this run, so abort the run and dispatch the spec again"},
		{name: "blocked receipt, no failure recorded", meta: blocked,
			advance: "abort the run and dispatch the spec again"},
		{name: "a specialist unit is resumed, whatever other gate waits", meta: specialists, gates: pending,
			advance: "resuming keeps the design and the passed units", resume: apigen.RunResumeResumeStepUnit, gateStep: "test"},
		{name: "its own gate still waits", meta: specialists,
			gates:   []apigen.RunGate{{Id: "it-3", Step: "implement", Unit: "storage", Attempt: 3, Status: "closed", ControlId: "it-3"}},
			advance: "retry or skip the pending implement gate for unit storage", gateStep: "implement"},
		{name: "a gate of the open workflow waits", meta: blocked, gates: pending,
			advance: "retry or skip the pending test gate for unit search", gateStep: "test"},
		{name: "a resumable failure is resumed",
			meta:    beadFields{"bf.flow": "full", "bf.phase": "implementing", "bf.blocked_unit": "storage", "bf.build_workflow": "build", "bf.verified_head": "abc"},
			failure: &apigen.RunFailure{Step: "integrate", Attempts: 3, MaxAttempts: 3, Error: "forge 502"}, gates: pending,
			advance: "then resume the run", resume: apigen.RunResumeResumeStepPublish, gateStep: "test"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			detail := apigen.RunDetail{Run: feature, Gates: test.gates}
			setRunNextAction(&detail, runBead{ID: "feature", Status: "open", Meta: test.meta}, nil, nil, test.failure)
			next := detail.NextAction
			if next.State != "blocked" || next.CurrentStep != "Blocked unit storage" {
				t.Fatalf("next action = %+v", next)
			}
			if !strings.Contains(next.AdvanceBy, test.advance) || strings.Contains(next.AdvanceBy, "request rework") {
				t.Fatalf("advance by %q, want %q", next.AdvanceBy, test.advance)
			}
			var resume apigen.RunResumeResumeStep
			if next.Resume != nil {
				resume = next.Resume.ResumeStep
			}
			gate := ""
			if next.PendingGate != nil {
				gate = next.PendingGate.Step
			}
			if resume != test.resume || gate != test.gateStep {
				t.Fatalf("resume %q, pending gate %q; want %q, %q", resume, gate, test.resume, test.gateStep)
			}
			// The runs list derives the same advice from the same facts.
			list := recordedNextAction(feature, runBead{ID: "feature", Status: "open", Meta: test.meta})
			addRunFailure(&list, feature, test.meta, test.failure)
			addPendingGate(&list, feature, test.meta, firstPendingGate(test.gates))
			if list.AdvanceBy != next.AdvanceBy || list.State != next.State {
				t.Fatalf("list %+v\ndetail %+v", list, next)
			}
		})
	}
}

// A run whose rework was aborted is finished at its published revision; the
// list, the detail and the stages say so and name the round.
func TestAbortedReworkReturnsToFinishedRun(t *testing.T) {
	for _, flow := range []string{"full", "direct"} {
		meta := beadFields{"bf.flow": flow, "bf.phase": "draft", "bf.pr_number": "7", "bf.published_head": "abc", "bf.round_aborted": "rework 1"}
		root := runBead{ID: "feature", Status: "closed", Closed: "2026-01-02T05:00:00Z", Meta: meta}
		detail := apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "closed"}}
		setRunNextAction(&detail, root, nil, nil, nil)
		next := detail.NextAction
		if next.State != "completed" || next.LastTransition != "Rework 1 aborted; the run is finished at its published revision" {
			t.Fatalf("%s: next action = %+v", flow, next)
		}
		if list := recordedNextAction(detail.Run, root); list.LastTransition != next.LastTransition {
			t.Fatalf("%s: list %+v, detail %+v", flow, list, next)
		}
		stages := runStages(&detail, root, nil)
		for _, stage := range stages {
			if stage.State != stageDone && stage.State != stageSkipped {
				t.Fatalf("%s: stage %+v", flow, stage)
			}
		}
		if draft := stages[len(stages)-1]; draft.Detail != "#7, rework 1 aborted" {
			t.Fatalf("%s: draft stage = %+v", flow, draft)
		}
		// The next round clears the note; an open run never shows it.
		meta["bf.phase"] = "implementing"
		if round := abortedRound(meta); round != "" {
			t.Fatalf("%s: open run notes %q", flow, round)
		}
	}
}
