package budget

import (
	"context"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

type usageTotals struct{ run, day, witness int64 }

func (u usageTotals) BudgetUsage(context.Context, string, time.Time) (int64, int64, int64, error) {
	return u.run, u.day, u.witness, nil
}

func TestWitnessLimitDoesNotFreezePipelineOrRestartAbortedSteps(t *testing.T) {
	ctx := context.Background()
	cfg := config.Config{CityDir: t.TempDir()}
	limit := int64(10)
	if err := cfg.SaveBudget(apigen.BudgetChange{Scope: "witness", Limit: &limit}); err != nil {
		t.Fatal(err)
	}
	st := usageTotals{0, 17, 10}
	f := gcexec.NewFake()
	f.Set("--rig demo bd close unit", "")
	f.Set("--rig demo bd show review --json", `[{"id":"review","status":"in_progress"}]`)
	f.Set("--rig demo bd update review --if-status in_progress --status deferred --set-metadata bf.budget_hold=true --set-metadata bf.budget_run=w --set-metadata bf.budget_track=witness --set-metadata bf.budget_reason=witness 10/10", "")
	if reason, err := Finish(ctx, f, st, cfg, "demo", "r", "unit", "pipeline"); err != nil || reason != "" {
		t.Fatal(reason, err)
	}
	if reason, err := Finish(ctx, f, st, cfg, "demo", "w", "review", "witness"); err != nil || reason != "witness 10/10" {
		t.Fatal(reason, err)
	}
	f.Set("--rig demo bd show canceled --json", `[{"id":"canceled","status":"closed"}]`)
	if reason, err := Finish(ctx, f, st, cfg, "demo", "w", "canceled", "witness"); err != nil || reason != "" {
		t.Fatal("aborted subject reopened", reason, err)
	}
	f.Set("--rig demo bd list --status deferred --include-ephemeral --limit 0 --metadata-field bf.budget_hold=true --json", `[
 {"id":"manual","status":"deferred"},{"id":"aborted","status":"closed","metadata":{"bf.budget_hold":true,"bf.budget_run":"w","bf.budget_track":"witness"}},
 {"id":"review","status":"deferred","metadata":{"bf.budget_hold":true,"bf.budget_run":"w","bf.budget_track":"witness"}}]`)
	if err := Reconcile(ctx, f, st, cfg, "demo"); err != nil {
		t.Fatal(err)
	}
	limit = 12
	if err := cfg.SaveBudget(apigen.BudgetChange{Scope: "witness", Limit: &limit}); err != nil {
		t.Fatal(err)
	}
	f.Set("--rig demo bd close review --reason Token budget allows the completed step to reach its gate", "")
	if err := Reconcile(ctx, f, st, cfg, "demo"); err != nil {
		t.Fatal(err)
	}
}

type recordingUsage struct{ runs []string }

func (u *recordingUsage) BudgetUsage(_ context.Context, run string, _ time.Time) (int64, int64, int64, error) {
	u.runs = append(u.runs, run)
	return 10, 10, 10, nil
}

// A Code Review step names its convoy in bf.run_id, which the agent passes,
// but its usage is recorded under the review bead: the run limit set for the
// review applies, and a held step records the review as its run.
func TestReviewStepMetersItsReviewRun(t *testing.T) {
	ctx := context.Background()
	cfg := config.Config{CityDir: t.TempDir()}
	limit := int64(10)
	if err := cfg.SaveBudget(apigen.BudgetChange{Scope: "run", Run: "rv-7", Limit: &limit}); err != nil {
		t.Fatal(err)
	}
	usage := &recordingUsage{}
	f := gcexec.NewFake()
	f.Set("--rig demo bd show lane --json", `[{"id":"lane","status":"in_progress","metadata":{"bf.review_id":"rv-7","bf.run_id":"cv-7"}}]`)
	f.Set("--rig demo bd update lane --if-status in_progress --status deferred --set-metadata bf.budget_hold=true --set-metadata bf.budget_run=rv-7 --set-metadata bf.budget_track=witness --set-metadata bf.budget_reason=run 10/10", "")
	if reason, err := Finish(ctx, f, usage, cfg, "demo", "cv-7", "lane", "witness"); err != nil || reason != "run 10/10" {
		t.Fatal(reason, err)
	}
	if len(usage.runs) != 1 || usage.runs[0] != "rv-7" {
		t.Fatalf("metered runs: %v", usage.runs)
	}
	if calls := f.Calls(); len(calls) != 2 {
		t.Fatalf("subject read more than once: %v", calls)
	}
}
