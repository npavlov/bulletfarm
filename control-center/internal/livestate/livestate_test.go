package livestate

import (
	"context"
	"errors"
	"fmt"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func fixture(t *testing.T, name string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestGCVersion(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("version --json", `{"commit":"abc","long":false,"ok":true,"schema_version":"1","version":"1.5.1"}`)
	c := &Client{Runner: f}
	v, err := c.GCVersion(context.Background())
	if err != nil || v != "1.5.1" {
		t.Fatalf("GCVersion = %q, %v", v, err)
	}
}

func TestListRunsObject(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy list --json", fixture(t, "convoy_list.json"))
	runs, err := (&Client{Runner: f}).ListRuns(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(runs) != 2 || runs[0].Id != "bf-run-1" || runs[1].Id != "bf-run-2" {
		t.Fatalf("runs not sorted or missing: %+v", runs)
	}
	r := runs[0]
	if r.Progress.Closed != 2 || r.Progress.Total != 4 || !r.Owned || r.Owner != "operator" || r.Target != "main" {
		t.Fatalf("run fields: %+v", r)
	}
	if len(r.UnitIds) != 4 {
		t.Fatalf("unit ids: %v", r.UnitIds)
	}
}

func TestListRunsJSONLines(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy list --json", fixture(t, "convoy_list.jsonl"))
	runs, err := (&Client{Runner: f}).ListRuns(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(runs) != 2 {
		t.Fatalf("want 2 runs, got %+v", runs)
	}
}

func TestListRunsEmptyIsNotNil(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy list --json", `{"schema_version":"1","ok":true,"convoys":[],"summary":{"total":0}}`)
	runs, err := (&Client{Runner: f}).ListRuns(context.Background())
	if err != nil || runs == nil || len(runs) != 0 {
		t.Fatalf("runs=%v err=%v", runs, err)
	}
}

func TestListRunsFailureEnvelope(t *testing.T) {
	f := gcexec.NewFake()
	failure := fixture(t, "failure.json")
	f.SetResponse("convoy list --json", gcexec.Response{
		Stdout: []byte(failure),
		Err:    &gcexec.ExitError{Args: []string{"convoy", "list", "--json"}, ExitCode: 1, Stdout: []byte(failure), Stderr: "bd list: exit status 1"},
	})
	_, err := (&Client{Runner: f}).ListRuns(context.Background())
	var up *UpstreamError
	if !errors.As(err, &up) || up.Code != "command_failed" {
		t.Fatalf("want upstream command_failed, got %v", err)
	}
}

func TestListRunsBadOutput(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy list --json", "not json")
	_, err := (&Client{Runner: f}).ListRuns(context.Background())
	var up *UpstreamError
	if !errors.As(err, &up) || up.Code != "bad_output" {
		t.Fatalf("want bad_output, got %v", err)
	}
}

func TestGetRun(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id bf-run-1", "[]")
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	if d.Run.Id != "bf-run-1" || d.Run.Progress.Total != 2 || len(d.Units) != 2 {
		t.Fatalf("detail: %+v", d)
	}
	u := d.Units[0]
	if u.Id != "bf-s1" || u.RunId != "bf-run-1" || u.Status != "closed" || u.Assignee != "architect" {
		t.Fatalf("unit: %+v", u)
	}
	if len(d.Run.UnitIds) != 2 {
		t.Fatalf("unit ids: %v", d.Run.UnitIds)
	}
}

func TestGetRunNotFound(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("convoy status bf-nope --json", gcexec.Response{
		Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(fixture(t, "failure.json")), Stderr: "gc convoy status: bead \"bf-nope\" not found"},
	})
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id bf-nope", "[]")
	_, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-nope")
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("want ErrNotFound, got %v", err)
	}
}

func TestGetRunRejectsFlagLikeID(t *testing.T) {
	f := gcexec.NewFake()
	_, err := (&Client{Runner: f}).GetRun(context.Background(), "--help")
	if !errors.Is(err, ErrNotFound) || len(f.Calls()) != 0 {
		t.Fatalf("flag-like id must not reach gc: err=%v calls=%v", err, f.Calls())
	}
}

func TestListOrders(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("order list --json", fixture(t, "order_list.json"))
	orders, err := (&Client{Runner: f}).ListOrders(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(orders) != 2 || orders[0].ScopedName != "app/nightly-cleanup" {
		t.Fatalf("orders: %+v", orders)
	}
	o := orders[1]
	if o.Type != "formula" || o.Formula != "review" || o.Trigger != "cooldown" || o.Interval != "5m" || !o.Enabled {
		t.Fatalf("order: %+v", o)
	}
	if orders[0].Enabled || orders[0].Rig != "app" || orders[0].Schedule != "0 3 * * *" {
		t.Fatalf("order: %+v", orders[0])
	}
}

func TestGetRunIncludesDurableGateOutputAfterCleanup(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"direct","bf.mode":"automatic","bf.phase":"draft","bf.pr_url":"https://example.invalid/project/pull/8","bf.build_workflow":"wf-1","bf.tester":false}}]`)
	f.Set(prefix+"--metadata-field bf.run_id=bf-run-1", `[{"id":"record-2","status":"closed","metadata":{"bf.kind":"gate_attempt","bf.gate_root":"wf-1","bf.gate_step":"solo","bf.gate_attempt":2,"bf.gate_exit":0,"bf.gate_stdout":"commands passed","bf.gate_truncated":false}}]`)
	f.Set(prefix+"--metadata-field gc.root_bead_id=wf-1", `[{"id":"logical","status":"closed","metadata":{"gc.kind":"ralph","gc.step_id":"solo","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"fail\"},{\"attempt\":\"2\",\"outcome\":\"pass\"}]"}}]`)
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	if d.Phase != "draft" || d.ProposalUrl == "" || len(d.Gates) != 2 || d.Gates[0].Outcome != "fail" || d.Gates[1].Stdout != "commands passed" || d.Gates[1].Id != "record-2" {
		t.Fatalf("unexpected run detail: %+v", d)
	}
	if d.Flow != "direct" || d.Mode != "automatic" {
		t.Fatalf("missing dispatch settings: %+v", d)
	}
}

// Attempts known only from a step's attempt log carry no time. They follow
// the attempt before them, with gc's reason as their output, instead of
// taking the step's creation time and sorting ahead of attempt 1.
func TestGetRunOrdersAttemptLogRetriesAfterTheirFirstAttempt(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set("bulletfarm design bf-run-1 --json", `{"run_id":"bf-run-1","phase":"blocked","plan_generation":1}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.mode":"automatic","bf.phase":"blocked","bf.review_workflow":"review-1"}}]`)
	f.Set(prefix+"--metadata-field bf.run_id=bf-run-1", `[{"id":"review-1-gate","status":"closed","created_at":"2026-12-08T13:10:18Z","metadata":{"bf.kind":"gate_attempt","bf.gate_root":"review-1","bf.gate_step":"review","bf.gate_attempt":1,"bf.gate_exit":1,"bf.gate_stderr":"design: revision requested"}}]`)
	f.Set(prefix+"--metadata-field gc.root_bead_id=review-1", `[
		{"id":"design-check","status":"closed","created_at":"2026-12-08T13:05:00Z","metadata":{"gc.kind":"check","gc.step_id":"design","gc.attempt":1,"gc.outcome":"pass"}},
		{"id":"review-step","status":"closed","created_at":"2026-12-08T12:59:14Z","closed_at":"2026-12-08T13:20:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"review","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"fail\"},{\"attempt\":\"2\",\"outcome\":\"fail\",\"reason\":\"attempt subject bf-x already failed\"},{\"attempt\":\"3\",\"outcome\":\"fail\",\"reason\":\"attempt subject bf-y already failed\"}]"}},
		{"id":"plan-check","status":"closed","created_at":"2026-12-08T13:30:00Z","metadata":{"gc.kind":"check","gc.step_id":"plan","gc.attempt":1,"gc.outcome":"pass"}}
	]`)
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, g := range d.Gates {
		got = append(got, fmt.Sprintf("%s/%d@%s:%s", g.Step, g.Attempt, g.RecordedAt, g.Stderr))
	}
	want := []string{
		"design/1@2026-12-08T13:05:00Z:",
		"review/1@2026-12-08T13:10:18Z:design: revision requested",
		"review/2@:attempt subject bf-x already failed",
		"review/3@2026-12-08T13:20:00Z:attempt subject bf-y already failed",
		"plan/1@2026-12-08T13:30:00Z:",
	}
	if !slices.Equal(got, want) {
		t.Fatalf("gates out of order:\n got %q\nwant %q", got, want)
	}
}

// An attempt known only from its step's attempt log takes the time its own
// work closed, when that iteration bead is still there: its check ran then.
func TestGetRunTimesAttemptLogRetriesFromTheirIteration(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set("bulletfarm design bf-run-1 --json", `{"run_id":"bf-run-1","phase":"blocked","plan_generation":1}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.mode":"automatic","bf.phase":"blocked","bf.review_workflow":"review-1"}}]`)
	f.Set(prefix+"--metadata-field bf.run_id=bf-run-1", "[]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=review-1", `[
		{"id":"review-step","status":"closed","created_at":"2026-12-08T12:59:14Z","closed_at":"2026-12-08T13:20:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"review","gc.attempt_log":"[{\"attempt\":\"1\",\"outcome\":\"fail\"},{\"attempt\":\"2\",\"outcome\":\"pass\"}]"}},
		{"id":"review-it-1","status":"closed","created_at":"2026-12-08T13:00:00Z","closed_at":"2026-12-08T13:08:00Z","metadata":{"gc.step_id":"review","gc.logical_bead_id":"review-step","gc.attempt":"1"}}
	]`)
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, g := range d.Gates {
		got = append(got, fmt.Sprintf("%s/%d@%s", g.Step, g.Attempt, g.RecordedAt))
	}
	want := []string{"review/1@2026-12-08T13:08:00Z", "review/2@2026-12-08T13:20:00Z"}
	if !slices.Equal(got, want) {
		t.Fatalf("attempt times:\n got %q\nwant %q", got, want)
	}
}

func TestGetRunIncludesDesignReviewGates(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set("bulletfarm design bf-run-1 --json", `{"run_id":"bf-run-1","phase":"reviewing","plan_generation":1}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.mode":"automatic","bf.phase":"reviewing","bf.review_workflow":"review-1"}}]`)
	f.Set(prefix+"--metadata-field bf.run_id=bf-run-1", "[]")
	f.Set(prefix+"--metadata-field gc.root_bead_id=review-1", `[{"id":"review-check","status":"closed","metadata":{"gc.kind":"check","gc.step_id":"review","gc.attempt":1,"gc.outcome":"pass"}}]`)
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	if len(d.Gates) != 1 || d.Gates[0].Id != "review-check" || d.Gates[0].Step != "review" || d.Gates[0].Outcome != "pass" {
		t.Fatalf("design review gate missing from run detail: %+v", d.Gates)
	}
}

func TestSkippedDependentIsVisibleInRunDetail(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set("bulletfarm design bf-run-1 --json", `{"run_id":"bf-run-1","phase":"blocked","plan_generation":1}`)
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.phase":"blocked"}}]`)
	f.Set(prefix+"--metadata-field bf.run_id=bf-run-1", `[{"id":"unit-b","status":"open","issue_type":"task","metadata":{"bf.unit_id":"b","bf.unit_paths":"[\"b\"]","bf.phase":"skipped","bf.blocked_by":"a","bf.implementation_role":"frontend","bf.tester":"false"}}]`)
	f.Set(prefix+"--metadata-field gc.drain_member_id=unit-b", "[]")
	d, err := (&Client{Runner: f}).GetRun(context.Background(), "bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	if len(d.Units) != 1 || d.Units[0].Status != "skipped" || d.Units[0].ImplementationRole != "frontend" || d.Units[0].Tester == nil || *d.Units[0].Tester {
		t.Fatalf("unexpected units: %+v", d.Units)
	}
}

func TestOnlyLatestCompletedIterationCanReceiveGateActions(t *testing.T) {
	root := "workflow"
	steps := []runBead{
		{ID: "logical", Status: "open", Meta: beadFields{"gc.kind": "ralph", "gc.check_mode": "exec", "gc.max_attempts": "2"}},
		{ID: "previous", Status: "closed", Meta: beadFields{"gc.logical_bead_id": "logical", "gc.step_id": "solo", "gc.attempt": "1"}},
		{ID: "current", Status: "open", Meta: beadFields{"gc.logical_bead_id": "logical", "gc.step_id": "solo", "gc.attempt": "2"}},
	}
	gates := make(map[string]apigen.RunGate)
	refused := map[string]string{"previous": "1", "current": "1"}
	placeOpenGates(openGates(root, "", steps), refused, true, gates)
	if len(gates) != 0 {
		t.Fatalf("stale operator action exposed: %+v", gates)
	}
	steps[2].Status = "closed"
	placeOpenGates(openGates(root, "", steps), refused, true, gates)
	if len(gates) != 1 || gates["workflow/solo/2"].ControlId != "current" {
		t.Fatalf("missing current gate: %+v", gates)
	}
}

func TestListFeaturesFindsOnlyActiveFeatureRootsAcrossRigs(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("rig list --json", `{"ok":true,"rigs":[{"name":"city","hq":true},{"name":"app"}]}`)
	const query = "bd list --type convoy --metadata-field bf.rig=app --has-metadata-key bf.flow --brief --limit 0 --json"
	f.Set("--rig app "+query, `[
		{"id":"b","metadata":{"bf.rig":"app","bf.flow":"direct"}},
		{"id":"closed","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full"}},
		{"id":"wrong","metadata":{"bf.rig":"other","bf.flow":"full"}},
		{"id":"qa","metadata":{"bf.rig":"app","bf.flow":"qa"}},
		{"id":"a","metadata":{"bf.rig":"app","bf.flow":"full"},"dependencies":[{"type":"tracks","depends_on_id":"missing"}]}
	]`)
	f.Set("--rig app bd show --include-dependents --json --id=a --id=b", `[
		{"id":"b","title":"Direct","status":"blocked","metadata":{"bf.rig":"app","bf.flow":"direct","bf.phase":"implementing","bf.spec_dir":"specs/direct"}},
		{"id":"a","title":"Full","status":"open","labels":["owned"],"created_at":"2025-01-01T00:00:00Z","metadata":{"convoy.owner":"crew","target":"release","bf.rig":"app","bf.flow":"full","bf.phase":"implementing","bf.spec_dir":"specs/full","bf.published_head":"abc"},
		 "dependencies":[{"id":"live","dependency_type":"tracks","status":"open","created_at":"2025-01-01T00:00:00Z"},
		                 {"id":"blocked-by","dependency_type":"blocks","status":"closed"}],
		 "dependents":[{"id":"live","dependency_type":"parent-child","status":"open","created_at":"2025-01-01T00:00:00Z"},
		               {"id":"old","dependency_type":"parent-child","status":"tombstone","created_at":"2024-01-01T00:00:00Z"},
		               {"id":"done","dependency_type":"parent-child","status":"closed","created_at":"2024-01-01T00:00:00Z"},
		               {"id":"tracked-by","dependency_type":"tracks","status":"open"}]}
	]`)
	client := &Client{Runner: f}
	got, err := client.ListFeatures(context.Background())
	want := []apigen.Run{
		{Id: "a", Title: "Full", Status: "open", Owned: true, Owner: "crew", Target: "release", Progress: apigen.Progress{Closed: 2, Total: 4}, UnitIds: []string{"missing", "done", "old", "live"},
			Kind: "feature", Flow: "full", Phase: "implementing", Source: "specs/full", CreatedAt: "2025-01-01T00:00:00Z", PublishedHead: "abc"},
		{Id: "b", Title: "Direct", Status: "blocked", Kind: "feature", Flow: "direct", Phase: "implementing", Source: "specs/direct"},
	}
	// Features carry their run type, source and next action like the runs list.
	for i := range got {
		if got[i].NextAction.CurrentStep != "Implementing" {
			t.Fatalf("feature %s next action = %+v", got[i].Id, got[i].NextAction)
		}
		got[i].NextAction = apigen.RunNextAction{}
	}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("features = %+v, error %v", got, err)
	}
	f = gcexec.NewFake()
	f.Set("--rig app "+query, "[]")
	got, err = (&Client{Runner: f, Rig: "app"}).ListFeatures(context.Background())
	if err != nil || got == nil || len(got) != 0 || len(f.Calls()) != 1 {
		t.Fatalf("empty rig = %+v, error %v, calls %v", got, err, f.Calls())
	}
}

func TestListFeaturesIncludesCompletedPublishedRevisionsOnlyOnRequest(t *testing.T) {
	f := gcexec.NewFake()
	const completedQuery = "--rig app bd list --all --type convoy --metadata-field bf.rig=app --has-metadata-key bf.flow --brief --limit 0 --json"
	f.Set(completedQuery, `[
		{"id":"feature-closed","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full"}},
		{"id":"feature-open","status":"open","metadata":{"bf.rig":"app","bf.flow":"direct"}}
	]`)
	f.Set("--rig app bd show --include-dependents --json --id=feature-closed --id=feature-open", `[
		{"id":"feature-closed","title":"Published export","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full","bf.published_head":"0123456789abcdef0123456789abcdef01234567"}},
		{"id":"feature-open","title":"Current export","status":"open","metadata":{"bf.rig":"app","bf.flow":"direct"}}
	]`)
	client := &Client{Runner: f, Rig: "app"}
	got, err := client.ListFeatures(context.Background(), true)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0].Id != "feature-closed" || got[0].PublishedHead != "0123456789abcdef0123456789abcdef01234567" || got[1].PublishedHead != "" {
		t.Fatalf("completed features = %+v", got)
	}
	if calls := f.Calls(); len(calls) != 2 || calls[0] != completedQuery {
		t.Fatalf("completed feature calls = %v", calls)
	}

	f = gcexec.NewFake()
	f.Set("--rig app bd list --type convoy --metadata-field bf.rig=app --has-metadata-key bf.flow --brief --limit 0 --json", `[
		{"id":"feature-closed","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full"}},
		{"id":"feature-open","status":"open","metadata":{"bf.rig":"app","bf.flow":"direct"}}
	]`)
	f.Set("--rig app bd show --include-dependents --json --id=feature-open", `[
		{"id":"feature-open","title":"Current export","status":"open","metadata":{"bf.rig":"app","bf.flow":"direct"}}
	]`)
	got, err = (&Client{Runner: f, Rig: "app"}).ListFeatures(context.Background())
	if err != nil || len(got) != 1 || got[0].Id != "feature-open" {
		t.Fatalf("default features = %+v, error %v", got, err)
	}
}

func TestGetRunUnitsReadsOnlyCurrentPlannedUnitsOrConvoyChildren(t *testing.T) {
	const prefix = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	const selected = prefix + "--metadata-field bf.run_id=bf-run-1 --has-metadata-key bf.unit_paths --brief --skip-labels"
	f := gcexec.NewFake()
	f.Set("convoy status bf-run-1 --json", fixture(t, "convoy_status.json"))
	f.Set(prefix+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.plan_workflow":"design","bf.build_workflow":"build","bf.rework_generation":2}}]`)
	f.Set(selected, `[
		{"id":"past","metadata":{"bf.unit_id":"api","bf.unit_paths":"[]","bf.rework_generation":1}},
		{"id":"current","assignee":"crew","title":"Implement API","issue_type":"task","status":"open","metadata":{"bf.unit_id":"api","bf.unit_paths":"[]","bf.rework_generation":2,"bf.implementation_role":"backend","bf.tester":true,"bf.phase":"implementing"}}
	]`)
	c := Client{Runner: f}
	units, err := c.GetRunUnits(context.Background(), "bf-run-1")
	tester := true
	want := []apigen.Unit{{Id: "current", RunId: "bf-run-1", Title: "Implement API", Status: "implementing", Type: "task", Assignee: "crew", ImplementationRole: "backend", Tester: &tester}}
	if err != nil || !reflect.DeepEqual(units, want) || len(f.Calls()) != 3 {
		t.Fatalf("units = %+v, error %v, calls %v", units, err, f.Calls())
	}
	f.Set(selected, "[]")
	units, err = c.GetRunUnits(context.Background(), "bf-run-1")
	if err != nil || len(units) != 2 || units[0].Id != "bf-s1" {
		t.Fatalf("native convoy units = %+v, error %v", units, err)
	}
}
