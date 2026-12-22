package store

import (
	"context"
	"database/sql"
	"io/fs"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// migrationsBefore returns the embedded migrations older than version.
func migrationsBefore(t *testing.T, version string) fstest.MapFS {
	t.Helper()
	older := fstest.MapFS{}
	entries, err := fs.ReadDir(migrationFS, "migrations")
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		if e.Name() >= version {
			continue
		}
		body, err := fs.ReadFile(migrationFS, "migrations/"+e.Name())
		if err != nil {
			t.Fatal(err)
		}
		older["migrations/"+e.Name()] = &fstest.MapFile{Data: body}
	}
	return older
}

// An older control center recorded a Code Review's usage under the convoy
// its workflow was cooked from. The migration moves what belongs to a review
// in the history to the review bead and marks the review attempts it cannot
// place yet, so the importer reads their claims once more. Pipeline usage is
// left alone.
func TestReviewRunMigrationMovesConvoyUsageToTheReview(t *testing.T) {
	ctx := context.Background()
	db, err := sql.Open("sqlite", "file:"+filepath.Join(t.TempDir(), "old.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := Migrate(ctx, db, migrationsBefore(t, "0008_")); err != nil {
		t.Fatal(err)
	}
	_, err = db.Exec(`INSERT INTO reviews(id,repository,change_number,reviewed_at,convoy_id) VALUES
		('rv-done','example/ledger',4,'2026-01-02T00:30:00Z','rv-done-convoy');
		INSERT INTO usage_attempts(id,session_id,run_id,unit_id,role,tier,formula,claimed_at,closed_at) VALUES
		('lane-a','s-lane','rv-done-convoy','correctness','reviewer','standard','bulletfarm-review-lanes','2026-01-02T00:10:00Z','2026-01-02T00:15:00Z'),
		('triage-b','s-triage','rv-live-convoy','triage','review-triage','cheap','bulletfarm-review','2026-01-03T00:10:00Z','2026-01-03T00:12:00Z'),
		('plan-c','s-plan','feat-1','','architect','strong','bulletfarm-plan','2026-01-01T00:00:00Z','2026-01-01T00:30:00Z');
		INSERT INTO token_usage(session_id,source_ref,run_id,unit_id,role,model,attempt_id,input_tokens,occurred_at) VALUES
		('s-lane','m1','rv-done-convoy','correctness','reviewer','sonnet-fixture','lane-a',10,'2026-01-02T00:11:00Z'),
		('s-triage','m2','rv-live-convoy','triage','review-triage','haiku-fixture','triage-b',20,'2026-01-03T00:11:00Z'),
		('s-plan','m3','feat-1','','architect','opus-fixture','plan-c',40,'2026-01-01T00:10:00Z')`)
	if err != nil {
		t.Fatal(err)
	}
	if err := Migrate(ctx, db, migrationFS); err != nil {
		t.Fatal(err)
	}
	s := &Store{DB: db}
	check := func(want int, q string) {
		t.Helper()
		var n int
		if err := db.QueryRow(q).Scan(&n); err != nil || n != want {
			t.Fatalf("%s: %d, want %d (%v)", q, n, want, err)
		}
	}
	check(1, `SELECT COUNT(*) FROM token_usage WHERE source_ref='m1' AND run_id='rv-done' AND unit_id='correctness'`)
	check(1, `SELECT COUNT(*) FROM usage_attempts WHERE id='lane-a' AND run_id='rv-done' AND reattribute=0`)
	// Not in the history yet: its claim names the review.
	check(1, `SELECT COUNT(*) FROM usage_attempts WHERE id='triage-b' AND run_id='rv-live-convoy' AND reattribute=1`)
	check(1, `SELECT COUNT(*) FROM usage_attempts WHERE id='plan-c' AND run_id='feat-1' AND reattribute=0`)
	check(1, `SELECT COUNT(*) FROM token_usage WHERE source_ref='m3' AND run_id='feat-1'`)
	awaiting, err := s.SessionsAwaitingClaims(ctx)
	if err != nil || len(awaiting) != 1 || !awaiting["s-triage"] {
		t.Fatalf("awaiting claims: %v %v", awaiting, err)
	}

	// The claim names the review: the attempt and its usage follow it.
	claimed := time.Date(2026, 1, 3, 0, 10, 0, 0, time.UTC)
	if err := s.RecordAttempts(ctx, []UsageAttempt{{ID: "triage-b", SessionID: "s-triage", RunID: "rv-live", UnitID: "triage",
		Role: "review-triage", Tier: "cheap", Formula: "bulletfarm-review", ClaimedAt: claimed, ClosedAt: claimed.Add(2 * time.Minute)}}); err != nil {
		t.Fatal(err)
	}
	if err := s.ClaimsResolved(ctx, "s-triage"); err != nil {
		t.Fatal(err)
	}
	check(1, `SELECT COUNT(*) FROM token_usage WHERE source_ref='m2' AND run_id='rv-live' AND unit_id='triage'`)
	if awaiting, err = s.SessionsAwaitingClaims(ctx); err != nil || len(awaiting) != 0 {
		t.Fatalf("still awaiting claims: %v %v", awaiting, err)
	}

	// The review's own ID reports its usage everywhere it is asked for.
	if tokens, _, err := s.RunTokens(ctx, "rv-done"); err != nil || tokens == nil || *tokens != 10 {
		t.Fatalf("run tokens: %v %v", tokens, err)
	}
	groups, err := s.Usage(ctx, "unit", UsageFilter{Run: "rv-done"}, nil)
	if err != nil || len(groups) != 1 || groups[0].Key != "correctness" || groups[0].Track != "Code Review" || groups[0].Tokens != 10 {
		t.Fatalf("usage by unit: %+v %v", groups, err)
	}
	runs, err := s.Usage(ctx, "run", UsageFilter{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	labels := map[string]string{}
	for _, g := range runs {
		labels[g.Key] = g.Track + " " + g.Label
	}
	if labels["rv-done"] != "Code Review example/ledger #4" || !strings.HasPrefix(labels["rv-live"], "Code Review") {
		t.Fatalf("usage by run: %+v", runs)
	}
	report, err := s.UsageReport(ctx, "rv-done", []apigen.ModelPrice{})
	if err != nil || report.Execution == nil || report.Execution.Usage.Tokens != 10 || len(report.Execution.Agents) != 1 ||
		report.Execution.Agents[0].UnitId != "correctness" || report.Execution.Agents[0].Role != "reviewer" {
		t.Fatalf("report: %+v %v", report.Execution, err)
	}
	history, err := s.ReviewHistory(ctx, "", 10, 0)
	if err != nil || len(history) != 1 || history[0].Tokens == nil || *history[0].Tokens != 10 {
		t.Fatalf("review history: %+v %v", history, err)
	}
}
