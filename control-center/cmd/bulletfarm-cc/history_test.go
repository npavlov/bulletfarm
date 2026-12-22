package main

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestHistoryRefreshReadsConfiguredRigStores(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	f := gcexec.NewFake()
	f.Set("rig list --json", `{"ok":true,"rigs":[{"name":"city","hq":true},{"name":"offline"},{"name":"widgets"}]}`)
	f.Set("bd list --json --limit 0 --type convoy --all", "[]")
	f.Set("bd list --json --limit 0 --status closed", "[]")
	f.Set("--rig widgets bd list --json --limit 0 --type convoy --all", "[]")
	f.Set("--rig widgets bd list --json --limit 0 --status closed", `[{"id":"r","status":"closed","metadata":{"bf.order_name":"review-widget","bf.verdict":"pass"}}]`)
	source := &livestate.Client{Runner: f}
	if err := importRigHistory(ctx, st, source); err == nil {
		t.Fatal("offline rig error lost")
	}
	rows, err := st.ReviewHistory(ctx, "", 5, 0)
	if err != nil || len(rows) != 1 || rows[0].ID != "r" {
		t.Fatalf("healthy rig missing: %v %v", rows, err)
	}
	source.Rig = "widgets"
	if err := importRigHistory(ctx, st, source); err != nil {
		t.Fatal(err)
	}
}

// A finished run is timed from the rig that holds its steps. One whose steps
// no rig holds any more says so, but only once every rig was read.
func TestRunTimingsAreRecordedOnce(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if _, err := st.DB.Exec(`INSERT INTO reviews(id,reviewed_at) VALUES('kept','2026-03-02T10:10:00Z'),('gone','2026-03-02T09:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	const read = "bd list --all --include-ephemeral --limit 0 --json"
	f := gcexec.NewFake()
	f.Set("rig list --json", `{"ok":true,"rigs":[{"name":"city","hq":true},{"name":"gadgets"},{"name":"widgets"}]}`)
	f.Set(read, "[]")
	f.Set("--rig gadgets "+read, `[{"id":"c","created_at":"2026-03-02T10:00:00Z","closed_at":"2026-03-02T10:10:00Z","metadata":{"gc.kind":"ralph","gc.step_id":"triage","bf.review_id":"kept","gc.outcome":"pass"}}]`)
	source := &livestate.Client{Runner: f}
	awaiting := func() int {
		t.Helper()
		runs, err := st.RunsAwaitingTiming(ctx, "widgets")
		if err != nil {
			t.Fatal(err)
		}
		return len(runs)
	}
	if err := importRunTimings(ctx, st, source); err == nil || awaiting() != 1 {
		t.Fatalf("with a rig that could not be read: %v, %d awaiting", err, awaiting())
	}
	f.Set("--rig widgets "+read, "[]")
	if err := importRunTimings(ctx, st, source); err != nil || awaiting() != 0 {
		t.Fatalf("with every rig read: %v, %d awaiting", err, awaiting())
	}
}
