package livestate

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const (
	convoyQuery = "--rig app bd list --type convoy --include-ephemeral --brief --skip-labels --limit 0 --json"
	reviewQuery = "--rig app bd list --has-metadata-key bf.review_watch --brief --limit 0 --json"
	beadQuery   = "--rig app bd list --all --include-ephemeral --include-gates --limit 0 --json "
	recordQuery = beadQuery + "--brief --skip-labels --created-after 2026-01-02T02:04:05Z"
)

// openRuns fakes a rig with n open feature runs, each with two planned units
// that are its convoy's tracked members and a current build workflow, so the
// list also reads the rig's failed steps. It returns the ids, sorted.
func openRuns(f *gcexec.Fake, n int) []string {
	ids := make([]string, n)
	var list, units []string
	for i := range ids {
		ids[i] = fmt.Sprintf("app-%03d", i)
		list = append(list, fmt.Sprintf(`{"id":%q,"title":"Feature %d","status":"open"}`, ids[i], i))
		for _, u := range []string{"api", "ui"} {
			units = append(units, fmt.Sprintf(`{"id":"%s-%s","status":"open","title":"Build %s","metadata":{"bf.run_id":%q,"bf.unit_id":%q,"bf.unit_paths":"[]"}}`, ids[i], u, u, ids[i], u))
		}
	}
	f.Set(convoyQuery, `{"issues":[`+strings.Join(list, ",")+`]}`)
	f.Set(reviewQuery, "[]")
	size := min(max(showChunk, (n+showChunks-1)/showChunks), showMax)
	for batch := range slices.Chunk(ids, size) {
		args := []string{"--rig app bd show --include-dependents --json"}
		var rows []string
		for _, id := range batch {
			args = append(args, "--id="+id)
			rows = append(rows, fmt.Sprintf(`{"id":%q,"title":"Feature","status":"open","issue_type":"convoy","created_at":"2026-01-02T03:04:05Z",`+
				`"metadata":{"bf.flow":"direct","bf.phase":"implementing","bf.build_workflow":"%s-wf"},"dependencies":[`+
				`{"id":"%s-api","title":"Build api","issue_type":"task","status":"closed","dependency_type":"tracks"},`+
				`{"id":"%s-ui","title":"Build ui","issue_type":"task","status":"open","dependency_type":"tracks"}]}`, id, id, id, id))
		}
		f.Set(strings.Join(args, " "), "["+strings.Join(rows, ",")+"]")
	}
	f.Set(recordQuery, `{"issues":[`+strings.Join(units, ",")+`]}`)
	f.Set(statusQuery, runningStatus)
	return ids
}

// The runs list costs the same few gc calls however many runs are open, and
// never asks gc for convoy progress (one `gc convoy list` takes seconds).
// Two lists, the shows, one read of the runs' records (failed steps, open
// gates, stages and held steps all come from it) and whether the city runs.
func TestListRunsCallsDoNotGrowWithRuns(t *testing.T) {
	for _, tc := range []struct{ runs, calls int }{{1, 5}, {16, 5}, {50, 8}, {200, 8}} {
		f := gcexec.NewFake()
		openRuns(f, tc.runs)
		runs, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		if len(runs) != tc.runs || runs[0].Progress.Closed != 1 || runs[0].Progress.Total != 2 || runs[0].Kind != "feature" || len(runs[0].Stages) == 0 {
			t.Fatalf("%d runs: got %d, first %+v", tc.runs, len(runs), runs[0])
		}
		calls := f.Calls()
		if len(calls) != tc.calls {
			t.Fatalf("%d runs: %d gc calls, want %d: %v", tc.runs, len(calls), tc.calls, calls)
		}
		recordReads := 0
		for _, call := range calls {
			if strings.Contains(call, "convoy list") || strings.Contains(call, "convoy status") {
				t.Fatalf("list asked gc for convoy progress: %s", call)
			}
			if call == recordQuery {
				recordReads++
			}
		}
		if recordReads != 1 {
			t.Fatalf("%d runs: %d record reads, want 1: %v", tc.runs, recordReads, calls)
		}
	}
}

// The event stream takes every run's units from the records the list read.
func TestRunsAndUnitsCallsDoNotGrowWithRuns(t *testing.T) {
	for _, n := range []int{1, 50} {
		f := gcexec.NewFake()
		openRuns(f, n)
		runs, units, err := (&Client{Runner: f, Rig: "app"}).RunsAndUnits(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		if len(runs) != n || len(units) != 2*n || units[0].Id != "app-000-api" || units[0].RunId != "app-000" {
			t.Fatalf("%d runs: %d runs, %d units %+v", n, len(runs), len(units), units[:1])
		}
		want := 5
		if n > showChunk {
			want = 8
		}
		if calls := f.Calls(); len(calls) != want {
			t.Fatalf("%d runs: %d gc calls: %v", n, len(calls), calls)
		}
	}
}

// A run's progress costs three gc calls however many workflows and units it
// has: its root and members in one show, its records in one read, and whether
// the city runs. Nothing comes from `gc convoy status`.
func TestGetRunProgressCalls(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig app bd show --include-dependents --json --id=app-run", `[{"id":"app-run","title":"Export","status":"open","issue_type":"convoy",
		"metadata":{"bf.flow":"full","bf.phase":"implementing","bf.plan_workflow":"plan-wf"},
		"dependencies":[{"id":"app-run-api","title":"Build api","issue_type":"task","status":"open","dependency_type":"tracks"}]}]`)
	f.Set(beadQuery+"--metadata-field bf.run_id=app-run", `[
		{"id":"unit-api","status":"open","metadata":{"bf.run_id":"app-run","bf.unit_id":"api","bf.unit_paths":"[]"}},
		{"id":"unit-ui","status":"open","metadata":{"bf.run_id":"app-run","bf.unit_id":"ui","bf.unit_paths":"[]"}}]`)
	f.Set(beadQuery+"--metadata-field gc.drain_member_id=unit-api", `[{"id":"api-wf","metadata":{"gc.kind":"workflow"}}]`)
	f.Set(beadQuery+"--metadata-field gc.drain_member_id=unit-ui", "[]")
	for _, root := range []string{"plan-wf", "api-wf"} {
		f.Set(beadQuery+"--metadata-field gc.root_bead_id="+root, "[]")
	}
	f.Set(statusQuery, runningStatus)
	d, err := (&Client{Runner: f, Rig: "app"}).GetRunProgress(context.Background(), "app-run")
	if err != nil {
		t.Fatal(err)
	}
	if d.Run.Kind != "feature" || len(d.Units) != 2 || d.Units[0].Id != "unit-api" {
		t.Fatalf("detail = %+v", d)
	}
	calls := f.Calls()
	if len(calls) != 3 {
		t.Fatalf("%d gc calls: %v", len(calls), calls)
	}
	for _, call := range calls {
		if strings.Contains(call, "convoy status") || strings.Contains(call, "bulletfarm design") {
			t.Fatalf("unexpected read for the progress view: %s", call)
		}
	}
}

// Without --skip-labels bd prints an array; with it, {"issues": [...]}.
func TestDecodeRowsReadsBothShapes(t *testing.T) {
	for _, out := range []string{`[{"id":"a"}]`, ` {"issues":[{"id":"a"}],"meta":{"count":1}}`} {
		rows, err := decodeRows[runBead]([]byte(out))
		if err != nil || len(rows) != 1 || rows[0].ID != "a" {
			t.Fatalf("%s: rows %+v, error %v", out, rows, err)
		}
	}
	if _, err := decodeRows[runBead]([]byte(`{"error":"no issues"}`)); err == nil {
		t.Fatal("an object without issues must not read as an empty list")
	}
}

// An idle rig, whose list holds no Bullet Farm run, reads no records. A closed
// run's records end with it, however much the store has grown since.
func TestRecordsAreReadOnlyForTheRunsShown(t *testing.T) {
	f := gcexec.NewFake()
	if rows, err := (&Client{Runner: f, Rig: "app"}).readRecords(context.Background(), nil); err != nil || rows != nil || len(f.Calls()) != 0 {
		t.Fatalf("no runs: rows %v, error %v, calls %v", rows, err, f.Calls())
	}
	const window = beadQuery + "--brief --skip-labels --created-after 2026-01-02T02:04:05Z"
	f.Set(window+" --created-before 2026-01-03T06:00:00Z", "[]")
	f.Set(window, "[]")
	closed := runBead{Status: "closed", Created: "2026-01-02T03:04:05Z", Closed: "2026-01-03T04:00:00Z", Updated: "2026-01-03T05:00:00Z"}
	open := runBead{Status: "open", Created: "2026-01-05T03:04:05Z"}
	for _, roots := range [][]runBead{{closed}, {closed, open}} {
		if _, err := (&Client{Runner: f, Rig: "app"}).readRecords(context.Background(), roots); err != nil {
			t.Fatal(err)
		}
	}
	if calls := f.Calls(); len(calls) != 2 || calls[1] != window {
		t.Fatalf("calls = %v", calls)
	}
}
