package livestate

import (
	"context"
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// statusQuery is `gc status --json`; runningStatus a running city whose rig
// "app" is not suspended.
const (
	statusQuery   = "status --json"
	runningStatus = `{"ok":true,"city_path":"/home/dev/cities/demo-city","controller":{"running":true},"running":true,"suspended":false,` +
		`"rigs":[{"name":"app","path":"/home/dev/src/app","suspended":false}]}`
)

func cityStatus(running, suspended, appSuspended bool) string {
	return fmt.Sprintf(`{"ok":true,"city_path":"/home/dev/cities/demo-city","controller":{"running":%t},"running":%t,"suspended":%t,`+
		`"rigs":[{"name":"app","path":"/home/dev/src/app","suspended":%t},{"name":"docs","path":"/home/dev/src/docs","suspended":true}]}`,
		running, running, suspended, appSuspended)
}

// gc status exits 1 for a stopped city and still prints its result; a
// status that cannot be read says nothing about the city.
func TestCityHaltReadsGCStatus(t *testing.T) {
	stopped := fixture(t, "status_stopped.json")
	for _, tc := range []struct {
		name     string
		rig      string
		response gcexec.Response
		cause    apigen.CityHaltHaltedBy
		resume   string
	}{
		{name: "running", rig: "app", response: gcexec.Response{Stdout: []byte(runningStatus)}},
		{name: "stopped city", rig: "demo", response: gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(stopped)}},
			cause: apigen.CityStopped, resume: "gc start /home/dev/cities/demo-city"},
		{name: "suspended city", rig: "app", response: gcexec.Response{Stdout: []byte(cityStatus(true, true, false))},
			cause: apigen.CitySuspended, resume: "gc --city /home/dev/cities/demo-city resume"},
		{name: "suspended rig", rig: "app", response: gcexec.Response{Stdout: []byte(cityStatus(true, false, true))},
			cause: apigen.RigSuspended, resume: "gc --city /home/dev/cities/demo-city rig resume app"},
		{name: "another rig suspended", rig: "app", response: gcexec.Response{Stdout: []byte(cityStatus(true, false, false))}},
		{name: "stopped wins over suspended", rig: "app", response: gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(cityStatus(false, true, true))}},
			cause: apigen.CityStopped, resume: "gc start /home/dev/cities/demo-city"},
		{name: "gc failed", rig: "app", response: gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "no city"}}},
		{name: "unreadable", rig: "app", response: gcexec.Response{Stdout: []byte("not json")}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := gcexec.NewFake()
			f.SetResponse(statusQuery, tc.response)
			halt := (&Client{Runner: f, Rig: tc.rig}).CityHalt(context.Background())
			if tc.cause == "" {
				if halt != nil {
					t.Fatalf("halt = %+v, want none", halt)
				}
				return
			}
			if halt == nil || halt.HaltedBy != tc.cause || halt.Resume != tc.resume || halt.Message == "" {
				t.Fatalf("halt = %+v, want %s with %q", halt, tc.cause, tc.resume)
			}
		})
	}
}

// One gc status answer serves the reads of the next few seconds: the event
// stream reads the runs every few seconds.
func TestCityHaltIsReusedBriefly(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(statusQuery, cityStatus(true, false, true))
	client := &Client{Runner: f, Rig: "app"}
	for range 3 {
		if halt := client.CityHalt(context.Background()); halt == nil || halt.HaltedBy != apigen.RigSuspended {
			t.Fatalf("halt = %+v", halt)
		}
	}
	if calls := f.Calls(); len(calls) != 1 {
		t.Fatalf("gc status read %d times: %v", len(calls), calls)
	}
}

// agreementRun is one open run of the agreement test: its root bead's
// metadata and the records that carry its bf.run_id.
type agreementRun struct {
	id, meta string
	records  []string
}

// agreementRuns cover each way a run's next action is derived from its
// records: a step a session holds, one it holds for a drained unit, no step held, a step no session took
// yet, units waiting on each other, an operator decision and a blocked unit.
var agreementRuns = []agreementRun{
	{id: "app-a", meta: `"bf.flow":"full","bf.phase":"planning"`, records: []string{
		`{"id":"a-plan","status":"in_progress","assignee":"app/bulletfarm.architect-1","metadata":{"bf.run_id":"app-a","gc.step_id":"plan","gc.root_bead_id":"wf-a","gc.session_id":"app/bulletfarm.architect-1","gc.run_target":"app/bulletfarm.architect"}}`}},
	{id: "app-b", meta: `"bf.flow":"direct","bf.phase":"implementing"`, records: []string{
		`{"id":"b-clarify","status":"closed","metadata":{"bf.run_id":"app-b","gc.step_id":"clarify","gc.root_bead_id":"wf-b"}}`}},
	{id: "app-c", meta: `"bf.flow":"full","bf.phase":"reviewing"`, records: []string{
		`{"id":"c-review","status":"in_progress","metadata":{"bf.run_id":"app-c","gc.step_id":"review","gc.run_target":"app/bulletfarm.design-reviewer","gc.root_bead_id":"wf-c"}}`}},
	{id: "app-d", meta: `"bf.flow":"full","bf.phase":"implementing"`, records: []string{
		`{"id":"d-api","status":"open","metadata":{"bf.run_id":"app-d","bf.unit_id":"api"}}`,
		`{"id":"d-ui","status":"open","metadata":{"bf.run_id":"app-d","bf.unit_id":"ui","bf.unit_needs":"[\"api\"]"}}`}},
	{id: "app-e", meta: `"bf.flow":"full","bf.phase":"awaiting_approval","bf.mode":"manual"`, records: []string{
		`{"id":"e-plan","status":"closed","metadata":{"bf.run_id":"app-e","gc.step_id":"plan","gc.root_bead_id":"wf-e"}}`}},
	{id: "app-f", meta: `"bf.flow":"full","bf.phase":"blocked","bf.blocked_unit":"api"`, records: []string{
		`{"id":"f-api","status":"closed","metadata":{"bf.run_id":"app-f","bf.unit_id":"api","bf.phase":"failed"}}`}},
	// gc cooks a workflow per unit; its steps name no run (drainedStep).
	{id: "app-g", meta: `"bf.flow":"full","bf.phase":"implementing"`, records: []string{
		`{"id":"g-checkout","status":"open","metadata":{"bf.run_id":"app-g","bf.unit_id":"checkout-recovery","bf.unit_paths":"[\"checkout\"]","gc.root_bead_id":"wf-g"}}`,
		`{"id":"g-mail","status":"open","metadata":{"bf.run_id":"app-g","bf.unit_id":"receipt-emails","bf.unit_paths":"[\"mail\"]","bf.unit_needs":"[\"checkout-recovery\"]"}}`}},
}

// The workflow gc cooked for app-g's unit checkout-recovery, and the step the
// Security specialist holds in it. As in gc, only the root names the unit's
// record, and the step names neither the run nor the unit.
const (
	drainedRoot = `{"id":"wf-unit","status":"open","metadata":{"gc.kind":"workflow","gc.drain_member_id":"g-checkout"}}`
	drainedStep = `{"id":"wf-unit.1","status":"in_progress","assignee":"hq-2b","metadata":{"gc.kind":"task","gc.step_id":"implement","gc.attempt":"2",` +
		`"gc.root_bead_id":"wf-unit","gc.session_id":"hq-2b","gc.run_target":"app/bulletfarm.security"}}`
)

// agreementCity fakes a rig with the agreement runs, for both the runs list
// and each run's detail, and a city whose gc status is status.
func agreementCity(status string) *gcexec.Fake {
	f := gcexec.NewFake()
	var list, roots, ids, all []string
	for _, run := range agreementRuns {
		list = append(list, fmt.Sprintf(`{"id":%q,"title":"Feature %s","status":"open"}`, run.id, run.id))
		root := fmt.Sprintf(`{"id":%q,"title":"Feature %s","status":"open","issue_type":"convoy","created_at":"2026-01-02T03:04:05Z",`+
			`"updated_at":"2026-01-02T04:00:00Z","metadata":{%s}}`, run.id, run.id, run.meta)
		roots = append(roots, root)
		ids = append(ids, "--id="+run.id)
		all = append(all, run.records...)
		f.Set("--rig app bd show --include-dependents --json --id="+run.id, "["+root+"]")
		f.Set(beadQuery+"--metadata-field bf.run_id="+run.id, "["+strings.Join(run.records, ",")+"]")
		f.Set(beadQuery+"--metadata-field gc.root_bead_id=wf-"+strings.TrimPrefix(run.id, "app-"), "[]")
	}
	f.Set(convoyQuery, `{"issues":[`+strings.Join(list, ",")+`]}`)
	f.Set(reviewQuery, "[]")
	f.Set("--rig app bd show --include-dependents --json "+strings.Join(ids, " "), "["+strings.Join(roots, ",")+"]")
	f.Set(beadQuery+"--has-metadata-key bf.run_id --brief --skip-labels --created-after 2026-01-02T02:04:05Z", `{"issues":[`+strings.Join(all, ",")+`]}`)
	f.Set("--rig app "+heldStepsQuery, `{"issues":[`+agreementRuns[0].records[0]+","+drainedStep+`]}`)
	f.Set("--rig app bd list --all --include-ephemeral --id wf-unit --brief --skip-labels --limit 0 --json", `{"issues":[`+drainedRoot+`]}`)
	f.Set(beadQuery+"--metadata-field gc.drain_member_id=g-checkout", "["+drainedRoot+"]")
	f.Set(beadQuery+"--metadata-field gc.drain_member_id=g-mail", "[]")
	f.Set(beadQuery+"--metadata-field gc.root_bead_id=wf-unit", "["+drainedStep+"]")
	f.Set(statusQuery, status)
	return f
}

// The runs list, the event stream and the run detail (`bulletfarm show`)
// derive a run's next action from the same recorded facts, so they say the
// same: what holds the step, what it waits for and who advances it. A
// stopped city or suspended rig holds up the runs that wait for Gas City or
// an agent alike, and leaves the operator's own decisions as they were.
func TestRunListAndDetailAgreeOnNextAction(t *testing.T) {
	want := map[string]struct {
		state, waiting, advance string
		halted                  bool
	}{
		"app-a": {state: "active", waiting: "Architect is writing the design", advance: "app/bulletfarm.architect-1"},
		"app-b": {state: "active", waiting: "Gas City to start the next step; no agent session holds one", advance: "Gas City"},
		"app-c": {state: "active", waiting: "An agent session to take the step", advance: "Gas City routes it to app/bulletfarm.design-reviewer"},
		"app-d": {state: "waiting", waiting: "ui waits for api", advance: "when api is finished"},
		"app-e": {state: "waiting", waiting: "Operator approval", advance: "approve the design"},
		"app-f": {state: "blocked", waiting: "blocked receipt or failed unit", advance: "abort the run"},
		"app-g": {state: "active", waiting: "Security is writing checkout-recovery", advance: "Security, session hq-2b"},
	}
	for _, city := range []struct {
		name   string
		status string
		halt   apigen.CityHaltHaltedBy
	}{
		{name: "running city", status: runningStatus},
		{name: "suspended rig", status: cityStatus(true, false, true), halt: apigen.RigSuspended},
	} {
		t.Run(city.name, func(t *testing.T) {
			f := agreementCity(city.status)
			client := &Client{Runner: f, Rig: "app"}
			runs, err := client.ListRuns(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			streamed, _, err := client.RunsAndUnits(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			if len(runs) != len(agreementRuns) || len(streamed) != len(runs) {
				t.Fatalf("listed %d, streamed %d runs", len(runs), len(streamed))
			}
			for i, run := range runs {
				detail, err := client.GetRunProgress(context.Background(), run.Id)
				if err != nil {
					t.Fatal(err)
				}
				if !reflect.DeepEqual(run.NextAction, detail.NextAction) {
					t.Fatalf("%s: list and detail differ\nlist   %+v\ndetail %+v", run.Id, run.NextAction, detail.NextAction)
				}
				if !reflect.DeepEqual(streamed[i].NextAction, detail.NextAction) {
					t.Fatalf("%s: stream and detail differ\nstream %+v\ndetail %+v", run.Id, streamed[i].NextAction, detail.NextAction)
				}
				next, expect := detail.NextAction, want[run.Id]
				halted := city.halt != "" && (expect.state == "active" || run.Id == "app-d")
				if halted {
					if next.Halted == nil || next.Halted.HaltedBy != city.halt || next.State != "waiting" || next.Holder != "" ||
						!strings.Contains(next.WaitingFor, "Rig app is suspended") || !strings.Contains(next.AdvanceBy, "rig resume app") {
						t.Fatalf("%s: next action = %+v", run.Id, next)
					}
					continue
				}
				if next.Halted != nil || string(next.State) != expect.state ||
					!strings.Contains(next.WaitingFor, expect.waiting) || !strings.Contains(next.AdvanceBy, expect.advance) {
					t.Fatalf("%s: next action = %+v, want %+v", run.Id, next, expect)
				}
			}
			statusReads := 0
			for _, call := range f.Calls() {
				if call == statusQuery {
					statusReads++
				}
			}
			if statusReads != 1 {
				t.Fatalf("gc status read %d times, want once for all the reads", statusReads)
			}
		})
	}
}

// An aborted run says it was aborted, whatever stopped it before: the
// blocked unit it records cannot be resolved any more, and its stages keep
// the unit that failed as failed rather than done.
func TestAbortedBlockedRunIsAborted(t *testing.T) {
	for _, status := range []string{"open", "closed"} {
		t.Run(status, func(t *testing.T) {
			meta := beadFields{"bf.flow": "full", "bf.phase": "aborted", "bf.abort_requested": "true", "bf.blocked_unit": "theme-toggle",
				"bf.unit_convoy": "units", "bf.build_workflow": "build"}
			if status == "open" {
				meta["bf.phase"] = "blocked"
			}
			root := runBead{ID: "app-run", Status: status, Created: "2026-01-02T03:04:05Z", Closed: "2026-01-02T05:00:00Z", Meta: meta}
			detail := apigen.RunDetail{Run: apigen.Run{Id: "app-run", Kind: "feature", Status: status},
				Units: []apigen.Unit{{Id: "unit-theme", Tester: boolPtr(true)}}}
			related := []runBead{{ID: "unit-theme", Status: "closed", Meta: beadFields{"bf.run_id": "app-run", "bf.unit_id": "theme-toggle",
				"bf.unit_paths": `["src"]`, "bf.phase": "failed"}}}
			setRunNextAction(&detail, root, related, nil, &apigen.RunFailure{Step: "implement", Unit: "theme-toggle", Attempts: 3, Error: "tests failed"})
			next := detail.NextAction
			if next.CurrentStep != "Run aborted" || !strings.HasPrefix(next.WaitingFor, "Nothing") || strings.Contains(next.AdvanceBy, "abort the run") {
				t.Fatalf("next action = %+v", next)
			}
			stages := runStages(&detail, root, related)
			got := map[string]apigen.RunStage{}
			for _, stage := range stages {
				got[stage.Id] = stage
			}
			if implement := got["implement"]; implement.State != stageFailed || implement.Detail != "0/1 units, unit theme-toggle failed, aborted" {
				t.Fatalf("implement stage = %+v", implement)
			}
			if test := got["test"]; test.State != stagePending {
				t.Fatalf("test stage = %+v", test)
			}
			list := recordedNextAction(detail.Run, root)
			if list.CurrentStep != next.CurrentStep || list.State != next.State {
				t.Fatalf("list %+v, detail %+v", list, next)
			}
		})
	}
}

// A run aborted while its clarifying questions waited, or while clarify
// ran, stopped at Questions: nothing after them started.
func TestAbortedDuringQuestionsStopsAtQuestions(t *testing.T) {
	for _, flow := range []string{"direct", "full"} {
		for _, state := range []string{"", "waiting"} {
			meta := beadFields{"bf.flow": flow, "bf.phase": "aborted", "bf.abort_requested": "true", "bf.questions": "ask",
				"bf.questions_state": state, "bf.questions_count": "2", "bf.build_workflow": "build", "bf.plan_workflow": "plan"}
			root := runBead{ID: "app-run", Status: "closed", Meta: meta}
			detail := apigen.RunDetail{Run: apigen.Run{Id: "app-run", Kind: "feature", Status: "closed"}}
			stages := runStages(&detail, root, nil)
			if stages[0].Id != "questions" || stages[0].State != stageFailed {
				t.Fatalf("%s, questions %q: stages %+v", flow, state, stages)
			}
			for _, stage := range stages[1:] {
				if stage.State != stagePending && stage.State != stageSkipped {
					t.Fatalf("%s, questions %q: %s is %s after an abort at Questions", flow, state, stage.Id, stage.State)
				}
			}
		}
	}
}
