package livestate

import (
	"context"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// pendingGateFake records a full-flow run implementing one unit whose test
// gate is an open exec check in the unit's nested workflow. iteration is the
// check's latest attempt; runMeta is added to the run bead's metadata.
func pendingGateFake(iteration, runMeta string) *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("convoy status demo-run --json", `{"schema_version":"1","ok":true,"convoy":{"id":"demo-run","title":"Feature: search","status":"open","owned":true},"progress":{"closed":0,"total":1},"children":[]}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	run := `{"id":"demo-run","title":"Feature: search","status":"open","issue_type":"convoy","updated_at":"2026-01-02T13:00:00Z","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"implementing","bf.plan_workflow":"plan","bf.build_workflow":"build","bf.crew_policy":"specialists"` + runMeta + `}}`
	unit := `{"id":"unit-a","status":"open","issue_type":"task","metadata":{"bf.run_id":"demo-run","bf.unit_id":"search-index","bf.unit_paths":"[\"src\"]","bf.implementation_role":"backend","bf.tester":"true"}}`
	workflow := `{"id":"unit-wf","status":"open","metadata":{"gc.kind":"workflow","gc.drain_member_id":"unit-a","gc.formula_name":"bulletfarm-unit-tested"}}`
	check := `{"id":"test-ctl","status":"open","metadata":{"gc.kind":"ralph","gc.check_mode":"exec","gc.root_bead_id":"unit-wf","gc.step_id":"test","gc.max_attempts":"3"}}`
	f.Set(prefix+"--id demo-run", "["+run+"]")
	f.Set(prefix+"--metadata-field bf.run_id=demo-run", "["+unit+"]")
	f.Set(prefix+"--metadata-field gc.drain_member_id=unit-a", "["+workflow+"]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=plan", "[]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=build", "[]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=unit-wf", "["+check+","+iteration+"]")
	// The runs list reads the same facts from the rig's open exec checks.
	f.Set("bd show --include-dependents --json --id=demo-run", "["+run+"]")
	f.Set("bd list --all --include-ephemeral --status closed --metadata-field gc.outcome=fail --brief --limit 0 --json", "[]")
	f.Set(pendingChecksQuery, "["+check+"]")
	f.Set("bd show --json --id=unit-wf", "["+workflow+"]")
	f.Set("bd show --json --id=unit-a", "["+unit+"]")
	return f
}

func testIteration(status, extra string) string {
	return `{"id":"it-1","status":"` + status + `","created_at":"2026-01-02T13:10:00Z","metadata":{"gc.root_bead_id":"unit-wf","gc.logical_bead_id":"test-ctl","gc.step_id":"test","gc.attempt":"1"` + extra + `}}`
}

// A unit gate that stopped and waits for the operator's retry or skip is a
// gate decision in the runs list, as in the run detail, `bulletfarm show`
// and get_run; one that is still running, or was skipped, is not.
func TestListAndDetailAgreeOnAPendingGate(t *testing.T) {
	tests := []struct {
		name, iteration, runMeta string
		pending                  bool
	}{
		{"stopped attempt waits for the operator", testIteration("closed", ""), "", true},
		{"attempt still running", testIteration("in_progress", ""), "", false},
		{"attempt skipped by the operator", testIteration("closed", `,"bf.gate_skip":"true"`), "", false},
		{"blocked receipt needs the operator, not the gate", testIteration("closed", `,"gc.failure_class":"hard"`), "", false},
		{"abort recorded", testIteration("closed", ""), `,"bf.abort_requested":"true"`, false},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			f := pendingGateFake(test.iteration, test.runMeta)
			detail, err := (&Client{Runner: f}).GetRunProgress(context.Background(), "demo-run")
			if err != nil {
				t.Fatal(err)
			}
			runs, _, err := (&Client{Runner: f}).addRunMetadata(context.Background(), []apigen.Run{{Id: "demo-run"}}, []byte("[]"))
			if err != nil {
				t.Fatal(err)
			}
			list, full := runs[0].NextAction, detail.NextAction
			if (list.PendingGate != nil) != test.pending || (full.PendingGate != nil) != test.pending {
				t.Fatalf("pending gate: list %+v, detail %+v", list.PendingGate, full.PendingGate)
			}
			if !test.pending {
				if list.State == "waiting" && list.CurrentStep == "Gate decision" {
					t.Fatalf("list waits for a gate decision: %+v", list)
				}
				return
			}
			if list.State != "waiting" || list.CurrentStep != "Gate decision" || list.Holder != "" {
				t.Fatalf("list next action = %+v", list)
			}
			if list.State != full.State || list.CurrentStep != full.CurrentStep || list.WaitingFor != full.WaitingFor || list.AdvanceBy != full.AdvanceBy {
				t.Fatalf("list %+v\ndetail %+v", list, full)
			}
			gate := list.PendingGate
			if gate.Step != "test" || gate.Unit != "search-index" || gate.Attempt != 1 || gate.ControlId != "it-1" || *full.PendingGate != *gate {
				t.Fatalf("pending gate: list %+v, detail %+v", gate, full.PendingGate)
			}
			if want := "test gate for unit search-index, which stopped at attempt 1"; !strings.Contains(list.WaitingFor, want) {
				t.Fatalf("waiting for %q lacks %q", list.WaitingFor, want)
			}
			if !strings.Contains(list.AdvanceBy, "Operator: retry or skip the gate") {
				t.Fatalf("advance by %q", list.AdvanceBy)
			}
		})
	}
}

// With no open exec check in the rig, the list reads no workflow.
func TestListPendingGatesReadsNoWorkflowWithoutOpenChecks(t *testing.T) {
	f := pendingGateFake(testIteration("closed", ""), "")
	f.Set(pendingChecksQuery, "[]")
	runs, _, err := (&Client{Runner: f}).addRunMetadata(context.Background(), []apigen.Run{{Id: "demo-run"}}, []byte("[]"))
	if err != nil {
		t.Fatal(err)
	}
	if runs[0].NextAction.PendingGate != nil {
		t.Fatalf("pending gate without an open check: %+v", runs[0].NextAction)
	}
	for _, call := range f.Calls() {
		if strings.Contains(call, "gc.root_bead_id=") || strings.Contains(call, "bd show --json") {
			t.Fatalf("read a workflow without an open check: %v", f.Calls())
		}
	}
}
