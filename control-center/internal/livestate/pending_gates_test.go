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
// check's latest attempt, verdict the exit code its gate run recorded ("" for
// a gate that has not finished); runMeta is added to the run bead's metadata.
func pendingGateFake(iteration, verdict, runMeta string) *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("convoy status demo-run --json", `{"schema_version":"1","ok":true,"convoy":{"id":"demo-run","title":"Feature: search","status":"open","owned":true},"progress":{"closed":0,"total":1},"children":[]}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	run := `{"id":"demo-run","title":"Feature: search","status":"open","issue_type":"convoy","updated_at":"2026-01-02T13:00:00Z","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"implementing","bf.plan_workflow":"plan","bf.build_workflow":"build","bf.crew_policy":"specialists"` + runMeta + `}}`
	unit := `{"id":"unit-a","status":"open","issue_type":"task","metadata":{"bf.run_id":"demo-run","bf.unit_id":"search-index","bf.unit_paths":"[\"src\"]","bf.implementation_role":"backend","bf.tester":"true"}}`
	workflow := `{"id":"unit-wf","status":"open","metadata":{"gc.kind":"workflow","gc.drain_member_id":"unit-a","gc.formula_name":"bulletfarm-unit-tested"}}`
	check := `{"id":"test-ctl","status":"open","metadata":{"gc.kind":"ralph","gc.check_mode":"exec","gc.root_bead_id":"unit-wf","gc.step_id":"test","gc.max_attempts":"3"}}`
	related, evidence := unit, ""
	if verdict != "" {
		evidence = `{"id":"it-1-gate","status":"closed","created_at":"2026-01-02T13:20:00Z","metadata":{"bf.kind":"gate_attempt","bf.run_id":"demo-run","bf.gate_root":"unit-wf","bf.gate_step":"test","bf.gate_unit":"search-index","bf.gate_attempt":"` + iterationAttempt(iteration) + `","bf.gate_iteration":"it-1","bf.gate_exit":"` + verdict + `"}}`
		related += "," + evidence
	}
	f.Set(prefix+"--id demo-run", "["+run+"]")
	f.Set(prefix+"--metadata-field bf.run_id=demo-run", "["+related+"]")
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
	f.Set("bd list --all --id it-1-gate --limit 0 --json", "["+evidence+"]")
	return f
}

func testIteration(status, attempt, extra string) string {
	if attempt != "1" {
		extra += `,"gc.kind":"task"` // as gc 1.5.1 writes a later attempt
	}
	return `{"id":"it-1","status":"` + status + `","created_at":"2026-01-02T13:10:00Z","metadata":{"gc.root_bead_id":"unit-wf","gc.logical_bead_id":"test-ctl","gc.step_id":"test","gc.attempt":"` + attempt + `"` + extra + `}}`
}

func iterationAttempt(iteration string) string {
	_, rest, _ := strings.Cut(iteration, `"gc.attempt":"`)
	attempt, _, _ := strings.Cut(rest, `"`)
	return attempt
}

// A unit gate whose recorded verdict refused the step's last attempt waits for
// the operator's retry or skip: a gate decision in the runs list, as in the
// run detail, `bulletfarm show` and get_run. One that has not run yet, is
// running, passed, was skipped or has attempts left is not.
func TestListAndDetailAgreeOnAPendingGate(t *testing.T) {
	const running = "The test gate for unit search-index to check attempt 3"
	tests := []struct {
		name, iteration, verdict, runMeta string
		pending                           bool
		waiting                           string
	}{
		{"refused last attempt waits for the operator", testIteration("closed", "3", ""), "1", "", true, ""},
		{"a gate that could not run on the last attempt waits too", testIteration("closed", "3", ""), "75", "", true, ""},
		{"finished attempt whose gate has no verdict yet", testIteration("closed", "3", ""), "", "", false, running},
		{"refused attempt with attempts left", testIteration("closed", "1", ""), "1", "", false, ""},
		{"passed attempt Gas City has not settled yet", testIteration("closed", "3", ""), "0", "", false, ""},
		{"attempt still running", testIteration("in_progress", "3", ""), "", "", false, ""},
		{"attempt skipped by the operator", testIteration("closed", "3", `,"bf.gate_skip":"true"`), "1", "", false, ""},
		{"blocked receipt needs the operator, not the gate", testIteration("closed", "3", `,"gc.failure_class":"hard"`), "", "", false, ""},
		{"abort recorded", testIteration("closed", "3", ""), "1", `,"bf.abort_requested":"true"`, false, ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			f := pendingGateFake(test.iteration, test.verdict, test.runMeta)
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
				if test.waiting != "" && (list.WaitingFor != test.waiting || full.WaitingFor != test.waiting || list.AdvanceBy != full.AdvanceBy) {
					t.Fatalf("want %q\nlist %+v\ndetail %+v", test.waiting, list, full)
				}
				if test.waiting == "" && (strings.Contains(list.WaitingFor, "to check attempt") || strings.Contains(full.WaitingFor, "to check attempt")) {
					t.Fatalf("waits for a gate that has nothing to check\nlist %+v\ndetail %+v", list, full)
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
			if gate.Step != "test" || gate.Unit != "search-index" || gate.Attempt != 3 || gate.ControlId != "it-1" || full.PendingGate.ControlId != gate.ControlId || full.PendingGate.Outcome != gate.Outcome {
				t.Fatalf("pending gate: list %+v, detail %+v", gate, full.PendingGate)
			}
			if want := "test gate for unit search-index, which stopped at attempt 3"; !strings.Contains(list.WaitingFor, want) {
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
	f := pendingGateFake(testIteration("closed", "3", ""), "1", "")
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
