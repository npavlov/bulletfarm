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
