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
			state:  "blocked", step: "Blocked unit storage", waiting: "blocked receipt", advance: "request rework",
		},
		{
			name:   "pending gate",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}, Gates: []apigen.RunGate{{Step: "test", Unit: "storage", Attempt: 2, ControlId: "iteration-2"}}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			state:  "waiting", step: "Gate test", waiting: "attempt 2", advance: "retry or skip",
		},
		{
			name:    "active execution",
			detail:  apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "in_progress"}},
			root:    runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			related: []runBead{{ID: "work", Status: "in_progress", Assignee: "session-1", Meta: beadFields{"gc.step_id": "implement"}}},
			state:   "active", step: "Implement", waiting: "active assignment", advance: "session-1",
		},
		{
			name:   "declared dependency wait",
			detail: apigen.RunDetail{Run: apigen.Run{Id: "feature", Kind: "feature", Status: "open"}},
			root:   runBead{ID: "feature", Meta: beadFields{"bf.phase": "implementing"}},
			related: []runBead{
				{ID: "one", Status: "open", Meta: beadFields{"bf.unit_id": "api"}},
				{ID: "two", Status: "open", Meta: beadFields{"bf.unit_id": "ui", "bf.unit_needs": `["api"]`}},
			},
			state: "waiting", step: "Unit dependencies", waiting: "ui waits for api", advance: "dependencies settle",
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
			setRunNextAction(&test.detail, test.root, test.related, nil)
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
