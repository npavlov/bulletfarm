package server

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestBudgetThresholdsOverridesAndUTCDay(t *testing.T) {
	ctx := context.Background()
	s, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	cfg := config.Config{CityDir: t.TempDir()}
	a := api{store: s, network: cfg}
	now := time.Now().UTC()
	for i, obs := range []struct {
		run, role string
		count     int64
		when      time.Time
	}{
		{"r", "solo", 1, now.AddDate(0, 0, -1)}, {"r", "solo", 7, now}, {"w", "reviewer", 3, now}, {"x", "", 1, now},
	} {
		err = s.RecordUsage(ctx, []store.UsageRecord{{SessionID: "s", SourceRef: string(rune('a' + i)), RunID: obs.run, Role: obs.role, Harness: "example", Model: "m", Input: obs.count, OccurredAt: obs.when}})
		if err != nil {
			t.Fatal(err)
		}
	}
	save := func(scope, run string, v int64) {
		t.Helper()
		if err := cfg.SaveBudget(apigen.BudgetChange{Scope: apigen.BudgetChangeScope(scope), Run: run, Limit: &v}); err != nil {
			t.Fatal(err)
		}
	}
	save("run", "", 10)
	save("day", "", 11)
	save("witness", "", 4)
	read := func(run string) []apigen.BudgetMeter {
		t.Helper()
		rows, err := a.budgetMeters(ctx, run)
		if err != nil {
			t.Fatal(err)
		}
		return rows
	}
	rows := read("r")
	if rows[0].Used != 8 || rows[0].Status != "warning" || rows[1].Used != 11 || rows[1].Status != "exhausted" || rows[2].Used != 3 || rows[2].Status != "ok" {
		t.Fatal(rows)
	}
	save("run", "r", 8)
	if m := read("r")[0]; m.Status != "exhausted" || !m.Override {
		t.Fatal(m)
	}
	save("run", "r", 0)
	if m := read("r")[0]; m.Status != "unlimited" || !m.Override {
		t.Fatal(m)
	}
	if err := cfg.SaveBudget(apigen.BudgetChange{Scope: "run", Run: "r", Inherit: true}); err != nil {
		t.Fatal(err)
	}
	if m := read("r")[0]; m.Status != "warning" || m.Override {
		t.Fatal(m)
	}
}
