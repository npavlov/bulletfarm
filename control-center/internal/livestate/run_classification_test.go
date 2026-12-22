package livestate

import (
	"context"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// A review dispatched by `bulletfarm review` is a task bead. gc 1.5.1 refuses
// a convoy read of it with "is not a convoy", in its envelope or on stderr.
// With a rig selected the run is read with a bead show, which finds the task
// bead directly.
func TestReviewTaskBeadOpensWhenGCSaysItIsNotAConvoy(t *testing.T) {
	const intake = `{"id":"demo-9f5","title":"Review example/widgets #7","status":"in_progress","issue_type":"task","metadata":{
		"bf.review_watch":"github/github.com/example/widgets","bf.order_name":"review-widgets","bf.forge":"github","bf.host":"github.com",
		"bf.repository":"example/widgets","bf.change_number":7,"bf.head_sha":"abc","bf.workflow_id":"review-workflow"}}`
	tests := []struct {
		name, rig string
		err       *gcexec.ExitError
	}{
		{"stderr only", "", &gcexec.ExitError{ExitCode: 1, Stderr: "gc convoy status: bead demo-9f5 is not a convoy"}},
		{"failure envelope", "", &gcexec.ExitError{ExitCode: 1, Stdout: []byte(`{"ok":false,"error":{"code":"command_failed","message":"gc convoy status: bead demo-9f5 is not a convoy"}}`)}},
		{"rig bead show", "demo", nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			f := gcexec.NewFake()
			list := "bd list --all --include-ephemeral --include-gates --limit 0 --json "
			if tt.rig != "" {
				list = "--rig " + tt.rig + " " + list
				f.Set("--rig "+tt.rig+" bd show --include-dependents --json --id=demo-9f5", "["+intake+"]")
			} else {
				f.SetResponse("convoy status demo-9f5 --json", gcexec.Response{Err: tt.err})
				f.Set(list+"--id demo-9f5", "["+intake+"]")
			}
			f.Set(list+"--metadata-field bf.run_id=demo-9f5", "[]")
			f.Set(list+"--metadata-field gc.root_bead_id=review-workflow", "[]")
			f.Set(strings.TrimSuffix(list, "bd list --all --include-ephemeral --include-gates --limit 0 --json ")+endedReviewsQuery, "[]")
			for _, read := range []func(*Client, context.Context, string) (apigen.RunDetail, error){(*Client).GetRun, (*Client).GetRunProgress} {
				detail, err := read(&Client{Runner: f, Rig: tt.rig}, context.Background(), "demo-9f5")
				if err != nil {
					t.Fatal(err)
				}
				if detail.Run.Kind != "review" || detail.Review == nil || detail.Review.OrderName != "review-widgets" || detail.NextAction.CurrentStep != "Code Review workflow" {
					t.Fatalf("review detail = %+v", detail)
				}
			}
		})
	}
}

// listFake answers the runs list for the given convoys (the rig's convoy
// list) and their batch show rows; reviews and failed step controls are
// optional.
func listFake(convoys, shown []string, show, reviews, failed string) *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("--rig app bd list --type convoy --include-ephemeral --brief --skip-labels --limit 0 --json", `[`+strings.Join(convoys, ",")+`]`)
	f.Set("--rig app bd list --has-metadata-key bf.review_watch --brief --limit 0 --json", firstNonempty(reviews, "[]"))
	ids := make([]string, 0, len(shown))
	for _, id := range shown {
		ids = append(ids, "--id="+id)
	}
	f.Set("--rig app bd show --include-dependents --json "+strings.Join(ids, " "), show)
	f.Set("--rig app bd list --all --include-ephemeral --status closed --metadata-field gc.outcome=fail --brief --limit 0 --json", firstNonempty(failed, "[]"))
	f.Set("--rig app "+pendingChecksQuery, "[]")
	f.Set("--rig app "+endedReviewsQuery, "[]")
	f.Set("--rig app "+undatedUnitsQuery, "[]")
	f.Set("--rig app "+heldStepsQuery, "[]")
	return f
}

// endedReviewsQuery reads the closed review workflows, read only when an open
// review records no outcome; its intakes have no creation time here.
const endedReviewsQuery = "bd list --all --include-ephemeral --status closed --has-metadata-key gc.var.review_bead --brief --skip-labels --limit 0 --json"

// undatedUnitsQuery reads the listed runs' unit records, for their stages,
// when a listed run has no creation time to bound the query.
const undatedUnitsQuery = "bd list --all --include-ephemeral --include-gates --limit 0 --json --has-metadata-key bf.run_id --brief --skip-labels"

// heldStepsQuery lists the rig's steps agent sessions hold, one read for every
// listed run that is at work.
const heldStepsQuery = "bd list --include-ephemeral --status in_progress --has-metadata-key gc.session_id --brief --skip-labels --limit 0 --json"

// pendingChecksQuery lists the rig's open exec checks, the runs list's one
// read for gates that wait for the operator.
const pendingChecksQuery = "bd list --include-ephemeral --status open,in_progress,blocked --metadata-field gc.kind=ralph --metadata-field gc.check_mode=exec --limit 0 --json"

// The pipeline's unit and crew convoys and gc's formula input convoys are
// bookkeeping for a run. The runs list, and the Budgets run selector that
// reads it, show only runs an operator started.
func TestListRunsHidesInternalConvoys(t *testing.T) {
	tests := []struct {
		name, row string
		listed    bool
	}{
		{"unit convoy recorded on its run", `{"id":"demo-a8j","title":"Units for demo-fkw","status":"open","metadata":{}}`, false},
		{"unit convoy of an earlier rework", `{"id":"demo-old","title":"Units for demo-fkw, rework 1","status":"open","metadata":{}}`, false},
		{"crew lane", `{"id":"demo-0jb","title":"Crew for demo-fkw: backend, tested, 1","status":"open","metadata":{"bf.run_id":"demo-fkw"}}`, false},
		{"crew lane of a rework", `{"id":"demo-rw","title":"Crew for demo-fkw-rw-2: security, untested, 2","status":"open","metadata":{}}`, false},
		{"formula input convoy", `{"id":"demo-in","title":"input convoy for demo-fkw-plan-1","status":"open","metadata":{"gc.synthetic":"true"}}`, false},
		{"convoy without run metadata", `{"id":"demo-old-run","title":"Older run","status":"open","metadata":{}}`, true},
		{"feature titled like a unit convoy", `{"id":"demo-units","title":"Units for demo-fkw","status":"open","metadata":{"bf.flow":"direct"}}`, true},
	}
	run := `{"id":"demo-fkw","title":"Feature: export","status":"open","metadata":{"bf.flow":"full","bf.phase":"implementing","bf.unit_convoy":"demo-a8j"}}`
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			id := tt.row[strings.Index(tt.row, `"id":"`)+6:]
			id = id[:strings.Index(id, `"`)]
			shown := []string{"demo-fkw", id}
			if id < "demo-fkw" {
				shown = []string{id, "demo-fkw"}
			}
			f := listFake([]string{`{"id":"demo-fkw","status":"open"}`, `{"id":"` + id + `","status":"open"}`}, shown, "["+run+","+tt.row+"]", "", "")
			runs, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			listed := false
			for _, r := range runs {
				listed = listed || r.Id == id
			}
			if listed != tt.listed || len(runs) != map[bool]int{true: 2, false: 1}[tt.listed] {
				t.Fatalf("listed %s = %v, runs %+v", id, listed, runs)
			}
		})
	}
}

// Dispatch records the target branch as bf.target; gc's convoy target is the
// fallback. The direct flow is part of the summary so the list names Solo.
func TestRunSummaryRecordsTargetAndFlow(t *testing.T) {
	tests := []struct {
		name, meta, target, flow string
	}{
		{"dispatch record", `"bf.flow":"full","bf.target":"main"`, "main", "full"},
		{"dispatch record over gc target", `"bf.flow":"direct","bf.target":"main","target":"release"`, "main", "direct"},
		{"gc target only", `"bf.flow":"full","target":"release"`, "release", "full"},
		{"none recorded", `"bf.flow":"full"`, "", "full"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			f := listFake([]string{`{"id":"demo-run","status":"open"}`}, []string{"demo-run"},
				`[{"id":"demo-run","title":"Feature","status":"open","metadata":{`+tt.meta+`}}]`, "", "")
			runs, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			if len(runs) != 1 || runs[0].Target != tt.target || runs[0].Flow != tt.flow {
				t.Fatalf("run = %+v", runs)
			}
		})
	}
}

// The list reads a failed step of a run's current workflow, so its state
// and Waiting for agree with run detail, `bulletfarm show` and get_run.
func TestListRunsReportsFailedWorkflowStep(t *testing.T) {
	control := `{"id":"integrate-step","status":"closed","closed_at":"2026-01-02T14:31:40Z","metadata":{"gc.kind":"ralph","gc.root_bead_id":"build","gc.step_id":"integrate","gc.outcome":"fail","gc.failed_attempt":"3","gc.max_attempts":"3"}}`
	iteration := `{"id":"it-3","status":"closed","metadata":{"gc.root_bead_id":"build","gc.step_id":"integrate","gc.outcome":"fail","gc.attempt":"3"}}`
	superseded := `{"id":"review-1-step","status":"closed","metadata":{"gc.kind":"ralph","gc.root_bead_id":"review-1","gc.step_id":"review","gc.outcome":"fail"}}`
	failed := "[" + control + "," + iteration + "," + superseded + "]"
	tests := []struct {
		name, meta, step, state string
		failure                 bool
	}{
		{"build workflow failed while implementing", `"bf.phase":"implementing"`, "Integrate failed", "blocked", true},
		{"build workflow is not current while replanning", `"bf.phase":"replanning"`, "Replanning", "active", false},
		{"abort recorded first", `"bf.phase":"implementing","bf.abort_requested":"true"`, "Run aborted", "blocked", false},
		{"blocked unit keeps its own step", `"bf.phase":"implementing","bf.blocked_unit":"api"`, "Blocked unit api", "blocked", true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			meta := `"bf.flow":"full","bf.plan_workflow":"plan-2","bf.review_workflow":"review-1","bf.build_workflow":"build",` + tt.meta
			f := listFake([]string{`{"id":"demo-run","status":"open"}`}, []string{"demo-run"},
				`[{"id":"demo-run","title":"Feature","status":"open","metadata":{`+meta+`}}]`, "", failed)
			runs, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			next := runs[0].NextAction
			if next.CurrentStep != tt.step || string(next.State) != tt.state || (next.Failure != nil) != tt.failure {
				t.Fatalf("next action = %+v", next)
			}
			if tt.failure && (next.Failure.Step != "integrate" || next.Failure.Attempts != 3 || next.Failure.MaxAttempts != 3 || next.Failure.FailedAt != "2026-01-02T14:31:40Z") {
				t.Fatalf("failure = %+v", next.Failure)
			}
		})
	}
	// No failed-step read when no listed run has a current workflow.
	f := listFake([]string{`{"id":"demo-run","status":"open"}`}, []string{"demo-run"}, `[{"id":"demo-run","title":"Feature","status":"open","metadata":{"bf.flow":"full"}}]`, "", "")
	if _, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background()); err != nil {
		t.Fatal(err)
	}
	for _, call := range f.Calls() {
		if strings.Contains(call, "gc.outcome=fail") {
			t.Fatalf("read failed steps without a current workflow: %v", f.Calls())
		}
	}
}

// The list and the run detail name the same failed step.
func TestListAndDetailAgreeOnAFailedStep(t *testing.T) {
	f := failedIntegrateFake("implementing")
	detail, err := (&Client{Runner: f}).GetRunProgress(context.Background(), "demo-run")
	if err != nil {
		t.Fatal(err)
	}
	f.Set("convoy list --json", `{"ok":true,"convoys":[{"id":"demo-run","status":"open"}]}`)
	f.Set("bd show --include-dependents --json --id=demo-run", `[{"id":"demo-run","status":"open","issue_type":"convoy","metadata":{
		"bf.flow":"full","bf.mode":"manual","bf.phase":"implementing","bf.plan_workflow":"plan-2","bf.review_workflow":"review-2","bf.build_workflow":"build"}}]`)
	f.Set("bd list --all --include-ephemeral --status closed --metadata-field gc.outcome=fail --brief --limit 0 --json",
		`[{"id":"integrate-step","status":"closed","closed_at":"2026-01-02T14:31:40Z","metadata":{"gc.kind":"ralph","gc.root_bead_id":"build","gc.step_id":"integrate","gc.outcome":"fail","gc.failed_attempt":"3","gc.max_attempts":"3"}}]`)
	f.Set(pendingChecksQuery, "[]")
	client := &Client{Runner: f}
	runs, _, err := client.addRunMetadata(context.Background(), []apigen.Run{{Id: "demo-run"}}, []byte("[]"))
	if err != nil {
		t.Fatal(err)
	}
	list, full := runs[0].NextAction, detail.NextAction
	if list.State != full.State || list.CurrentStep != full.CurrentStep || list.Failure.Step != full.Failure.Step ||
		list.Failure.Attempts != full.Failure.Attempts || list.AdvanceBy != full.AdvanceBy || list.LastTransitionAt != full.LastTransitionAt {
		t.Fatalf("list %+v\ndetail %+v", list, full)
	}
	if !strings.Contains(list.WaitingFor, "failed after 3 of 3 attempts") {
		t.Fatalf("list waiting for = %q", list.WaitingFor)
	}
}

// The Harvest lists closed runs of every type, newest first, with their
// source and how they ended; internal and metadata-less convoys stay out.
func TestListFinishedRunsIsTheHarvest(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig app bd list --all --status closed --type convoy --metadata-field bf.rig=app --brief --limit 0 --json", `[
		{"id":"demo-d7w","title":"Feature: export","status":"closed","created_at":"2026-01-01T00:00:00Z","closed_at":"2026-01-02T10:00:00Z","updated_at":"2026-01-02T11:00:00Z",
		 "metadata":{"bf.rig":"app","bf.flow":"direct","bf.phase":"aborted","bf.spec_ref":"specs/export","bf.target":"main"}},
		{"id":"demo-xsr","title":"Feature: csv","status":"closed","closed_at":"2026-01-03T10:00:00Z","labels":["owned"],
		 "metadata":{"bf.rig":"app","bf.flow":"full","bf.phase":"draft","bf.spec_dir":"specs/csv","bf.published_head":"abc","bf.pr_url":"https://example.invalid/pr/1"}},
		{"id":"demo-slr","title":"Manual QA: csv","status":"closed","closed_at":"2026-01-04T10:00:00Z","metadata":{"bf.rig":"app","bf.qa_source":"demo-xsr","bf.qa_state":"done"}},
		{"id":"demo-a8j","title":"Units for demo-xsr","status":"closed","closed_at":"2026-01-05T10:00:00Z","metadata":{}},
		{"id":"demo-0jb","title":"Crew for demo-xsr: backend, tested, 1","status":"closed","metadata":{"bf.run_id":"demo-xsr","bf.rig":"app"}},
		{"id":"demo-in","title":"input convoy","status":"closed","metadata":{"gc.synthetic":"true","bf.rig":"app","bf.flow":"full"}}
	]`)
	f.Set("--rig app bd list --all --status closed --has-metadata-key bf.review_watch --brief --limit 0 --json", `[
		{"id":"demo-sdo","title":"Review example/widgets #7","status":"closed","closed_at":"2026-01-05T09:00:00Z","metadata":{
		 "bf.review_watch":"github/github.com/example/widgets","bf.review_outcome":"pass","bf.review_finished_at":"2026-01-06T09:00:00Z",
		 "bf.forge":"github","bf.host":"github.com","bf.repository":"example/widgets","bf.change_number":7}},
		{"id":"demo-open","title":"Review example/widgets #8","status":"in_progress","metadata":{"bf.review_watch":"github/github.com/example/widgets"}}
	]`)
	runs, err := (&Client{Runner: f, Rig: "app"}).ListFinishedRuns(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, r := range runs {
		got = append(got, string(r.Id)+"="+string(r.Kind)+"/"+r.Source+"/"+r.NextAction.CurrentStep+"@"+r.NextAction.LastTransitionAt)
	}
	want := []string{
		"demo-sdo=review/example/widgets #7/Code Review Pass@2026-01-06T09:00:00Z",
		"demo-slr=qa/Feature csv/Manual QA Done@2026-01-04T10:00:00Z",
		"demo-xsr=feature/specs/csv/Draft@2026-01-03T10:00:00Z",
		"demo-d7w=feature/specs/export/Run aborted@2026-01-02T10:00:00Z",
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("harvest\n got: %s\nwant: %s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
	if aborted := runs[3]; aborted.Target != "main" || aborted.Flow != "direct" || aborted.CreatedAt != "2026-01-01T00:00:00Z" {
		t.Fatalf("aborted run = %+v", aborted)
	}
	if runs[2].PublishedHead != "abc" || !runs[2].Owned {
		t.Fatalf("harvested feature = %+v", runs[2])
	}
}

// Gate attempts are listed in the order they were recorded. A step that ran
// again in a later workflow (a design revision) starts a new round.
func TestOrderGatesFollowsTheLifecycleWithRounds(t *testing.T) {
	gate := func(step, unit, at string, attempt int) apigen.RunGate {
		return apigen.RunGate{Id: step + at, Step: step, Unit: unit, Attempt: attempt, RecordedAt: "2026-01-02T" + at + ":00Z"}
	}
	gates := map[string]apigen.RunGate{
		"plan-2/plan/1":      gate("plan", "", "11:00", 1),
		"plan-1/clarify/1":   gate("clarify", "", "09:00", 1),
		"build/integrate/2":  gate("integrate", "", "15:00", 2),
		"plan-1/plan/1":      gate("plan", "", "09:30", 1),
		"review-2/review/1":  gate("review", "", "12:00", 1),
		"review-1/review/1":  gate("review", "", "10:00", 1),
		"build/integrate/1":  gate("integrate", "", "14:00", 1),
		"unit-a/implement/1": gate("implement", "api", "13:00", 1),
		"build/integrate/3":  gate("integrate", "", "16:00", 3),
	}
	var got []string
	for _, g := range orderGates(gates) {
		got = append(got, g.Unit+":"+g.Step+"#"+string(rune('0'+g.Round))+"."+string(rune('0'+g.Attempt)))
	}
	want := ":clarify#1.1 :plan#1.1 :review#1.1 :plan#2.1 :review#2.1 api:implement#1.1 :integrate#1.1 :integrate#1.2 :integrate#1.3"
	if strings.Join(got, " ") != want {
		t.Fatalf("gates\n got: %s\nwant: %s", strings.Join(got, " "), want)
	}
	// Attempts without a recorded time keep lifecycle order.
	untimed := map[string]apigen.RunGate{
		"b/integrate/1": {Id: "c", Step: "integrate", Attempt: 1},
		"p/plan/1":      {Id: "b", Step: "plan", Attempt: 1},
		"p/clarify/1":   {Id: "a", Step: "clarify", Attempt: 1},
	}
	got = nil
	for _, g := range orderGates(untimed) {
		got = append(got, g.Step)
	}
	if strings.Join(got, " ") != "clarify plan integrate" {
		t.Fatalf("untimed order = %v", got)
	}
}
