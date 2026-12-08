package store

import (
	"context"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// An active full-flow run is not in the history yet. Its crews' attempts name
// it, so its usage is reported under each formula it ran in rather than left
// unattributed.
func TestUsageReportIncludesActiveRunsByFormula(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	at := func(minute int) time.Time { return time.Date(2026, 1, 1, 0, minute, 0, 0, time.UTC) }
	attempts := []UsageAttempt{
		{ID: "plan", SessionID: "architect", RunID: "feat-1", UnitID: "", Role: "architect", Formula: "bulletfarm-plan", ClaimedAt: at(0), ClosedAt: at(10)},
		{ID: "review", SessionID: "reviewer", RunID: "feat-1", Role: "design-reviewer", Formula: "bulletfarm-design-review", ClaimedAt: at(10), ClosedAt: at(15)},
		{ID: "unit-a", SessionID: "security", RunID: "feat-1", UnitID: "filter", Role: "security", Formula: "bulletfarm-unit-tested", ClaimedAt: at(20), ClosedAt: at(40)},
		{ID: "test-a", SessionID: "tester", RunID: "feat-1", UnitID: "filter", Role: "tester", Formula: "bulletfarm-unit-tested", ClaimedAt: at(40)},
		// An attempt recorded before formulas were: it falls back to its run's.
		{ID: "older", SessionID: "integrator", RunID: "feat-1", Role: "integrator", ClaimedAt: at(45)},
	}
	if err := s.RecordAttempts(ctx, attempts); err != nil {
		t.Fatal(err)
	}
	records := []UsageRecord{
		{SessionID: "architect", SourceRef: "1", AttemptID: "plan", RunID: "feat-1", Role: "architect", Harness: "claude", Model: "strong", Input: 100, OccurredAt: at(1)},
		{SessionID: "reviewer", SourceRef: "1", AttemptID: "review", RunID: "feat-1", Role: "design-reviewer", Harness: "claude", Model: "standard", Input: 40, OccurredAt: at(11)},
		{SessionID: "security", SourceRef: "1", AttemptID: "unit-a", RunID: "feat-1", UnitID: "filter", Role: "security", Harness: "claude", Model: "cheap", Input: 30, OccurredAt: at(21)},
		{SessionID: "tester", SourceRef: "1", AttemptID: "test-a", RunID: "feat-1", UnitID: "filter", Role: "tester", Harness: "claude", Model: "standard", Input: 20, OccurredAt: at(41)},
		{SessionID: "integrator", SourceRef: "1", AttemptID: "older", RunID: "feat-1", Role: "integrator", Harness: "claude", Model: "cheap", Input: 5, OccurredAt: at(46)},
		// A run no claim, active run or history knows stays unattributed.
		{SessionID: "stray", SourceRef: "1", RunID: "gone", Harness: "claude", Model: "cheap", Input: 7, OccurredAt: at(50)},
	}
	if err := s.RecordUsage(ctx, records); err != nil {
		t.Fatal(err)
	}
	active := ActiveRun{ID: "feat-1", Title: "Feature: claim filter", StartedAt: "2025-12-31T23:59:00Z"}
	report, err := s.UsageReport(ctx, "", nil, active)
	if err != nil {
		t.Fatal(err)
	}
	if report.Unattributed.Tokens != 7 || report.Unattributed.Observations != 1 {
		t.Fatalf("unattributed: %+v", report.Unattributed)
	}
	byFormula := map[string]apigen.FormulaUsage{}
	var total int64
	for _, formula := range report.Formulas {
		byFormula[formula.Formula] = formula
		total += formula.Usage.Tokens
	}
	if len(byFormula) != 4 || total != 195 {
		t.Fatalf("formulas: %+v", report.Formulas)
	}
	plan := byFormula["bulletfarm-plan"]
	if plan.Usage.Tokens != 100 || plan.Runs != 1 || plan.MeasuredRuns != 1 || len(plan.Executions) != 1 ||
		plan.Executions[0].RunId != "feat-1" || plan.Executions[0].Title != "Feature: claim filter" ||
		plan.ElapsedSeconds != 600 || plan.UnmeasuredElapsedRuns != 0 {
		t.Fatalf("plan: %+v", plan)
	}
	crew := byFormula["bulletfarm-unit-tested"]
	// The tester's claim is still open: the unit's elapsed time is not known yet.
	if crew.Usage.Tokens != 50 || crew.Runs != 1 || crew.UnmeasuredElapsedRuns != 1 || crew.Executions[0].StartedAt != "2026-01-01T00:20:00Z" {
		t.Fatalf("crew: %+v", crew)
	}
	if byFormula[""].Usage.Tokens != 5 || byFormula["bulletfarm-design-review"].Usage.Tokens != 40 {
		t.Fatalf("fallback or review: %+v", report.Formulas)
	}

	detail, err := s.UsageReport(ctx, "feat-1", nil, active)
	if err != nil {
		t.Fatal(err)
	}
	execution := detail.Execution
	if execution == nil || execution.Usage.Tokens != 195 || len(execution.Agents) != 5 || execution.Formula != "" ||
		execution.Title != "Feature: claim filter" || execution.FinishedAt != "" || execution.ElapsedSeconds != nil {
		t.Fatalf("execution: %+v", execution)
	}
	formulas := map[string]string{}
	for _, agent := range execution.Agents {
		formulas[agent.AttemptId] = agent.Formula
	}
	if formulas["unit-a"] != "bulletfarm-unit-tested" || formulas["plan"] != "bulletfarm-plan" || formulas["older"] != "" {
		t.Fatalf("agent formulas: %+v", formulas)
	}

	// Without live state the run is still reported, titled by nothing and
	// started at its first claim.
	report, err = s.UsageReport(ctx, "", nil)
	if err != nil || report.Unattributed.Tokens != 7 {
		t.Fatalf("without live state: %+v %v", report.Unattributed, err)
	}
	for _, formula := range report.Formulas {
		if formula.Formula == "bulletfarm-plan" && (formula.Executions[0].Title != "" || formula.Executions[0].StartedAt != "2026-01-01T00:00:00Z") {
			t.Fatalf("untitled execution: %+v", formula.Executions[0])
		}
	}
}

// Attempts recorded before formulas were are NULL until the importer fills
// them; a later attempt without a formula never erases a known one.
func TestAttemptFormulaIsFilledOnceAndKept(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	claimed := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	if _, err := s.DB.Exec(`INSERT INTO usage_attempts(id,session_id,run_id,claimed_at) VALUES ('old','s1','r','2026-01-01T00:00:00Z'),('gone','s2','r','2026-01-01T00:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	missing, err := s.SessionsMissingFormula(ctx)
	if err != nil || !missing["s1"] || !missing["s2"] {
		t.Fatalf("missing: %v %v", missing, err)
	}
	if err := s.RecordAttempts(ctx, []UsageAttempt{{ID: "old", SessionID: "s1", RunID: "r", Formula: "bulletfarm-plan", ClaimedAt: claimed}}); err != nil {
		t.Fatal(err)
	}
	if err := s.RecordAttempts(ctx, []UsageAttempt{{ID: "old", SessionID: "s1", RunID: "r", ClaimedAt: claimed}}); err != nil {
		t.Fatal(err)
	}
	if err := s.FormulasResolved(ctx, "s2"); err != nil {
		t.Fatal(err)
	}
	var formula string
	if err := s.DB.QueryRow(`SELECT formula FROM usage_attempts WHERE id='old'`).Scan(&formula); err != nil || formula != "bulletfarm-plan" {
		t.Fatalf("kept formula %q %v", formula, err)
	}
	if missing, err = s.SessionsMissingFormula(ctx); err != nil || len(missing) != 0 {
		t.Fatalf("still missing: %v %v", missing, err)
	}
}

// A specialist crew's convoy carries its run's ID: it is a workflow of that
// run, not a run, so the history neither records it nor keeps an earlier row.
func TestImportHistorySkipsCrewConvoys(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	if _, err := s.DB.Exec(`INSERT INTO runs(id,title,formula) VALUES ('crew-1','Crew for feat-1: security, tested, 1','bulletfarm-crew-tested');
		INSERT INTO units(id,run_id) VALUES ('m1','crew-1')`); err != nil {
		t.Fatal(err)
	}
	f := gcexec.NewFake()
	const prefix = "--rig demo bd list --json --limit 0 "
	f.Set(prefix+"--type convoy --all", `[
	  {"id":"feat-1","issue_type":"convoy","status":"closed","closed_at":"2026-01-02T00:00:00Z","metadata":{"bf.spec_dir":"specs/filter","bf.flow":"full"}},
	  {"id":"crew-1","issue_type":"convoy","title":"Crew for feat-1: security, tested, 1","status":"closed","metadata":{"bf.run_id":"feat-1"},"dependencies":[{"type":"tracks","depends_on_id":"m1"}]}]`)
	f.Set(prefix+"--status closed", `[
	  {"id":"lane","status":"closed","closed_at":"2026-01-01T12:00:00Z","metadata":{"gc.kind":"workflow","gc.input_convoy_id":"crew-1","gc.outcome":"pass","gc.formula_name":"bulletfarm-crew-tested"}},
	  {"id":"m1","status":"closed","metadata":{"bf.unit_id":"filter","bf.run_id":"feat-1"}}]`)
	if err := s.ImportHistory(ctx, f, "demo"); err != nil {
		t.Fatal(err)
	}
	var ids string
	if err := s.DB.QueryRow(`SELECT group_concat(id) FROM runs`).Scan(&ids); err != nil || ids != "feat-1" {
		t.Fatalf("runs: %q %v", ids, err)
	}
	var units int
	if err := s.DB.QueryRow(`SELECT count(*) FROM units WHERE run_id='crew-1'`).Scan(&units); err != nil || units != 0 {
		t.Fatalf("crew units: %d %v", units, err)
	}
}
