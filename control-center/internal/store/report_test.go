package store

import (
	"context"
	"errors"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestUsageReportReconcilesFormulasAttemptsAndRetries(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	_, err = s.DB.Exec(`INSERT INTO runs(id,title,formula,started_at,finished_at) VALUES
		('build-1','First build','pipeline','2026-01-01T00:00:00Z','2026-01-01T01:00:00Z'),
		('build-2','Silent build','pipeline','2026-01-02T00:00:00Z','2026-01-02T00:30:00Z'),
		('review-1','Review change','witness','2026-01-03T00:00:00Z','2026-01-03T00:10:00Z')`)
	if err != nil {
		t.Fatal(err)
	}
	at := func(value string) time.Time {
		parsed, err := time.Parse(time.RFC3339Nano, value)
		if err != nil {
			t.Fatal(err)
		}
		return parsed
	}
	attempts := []UsageAttempt{
		{ID: "plan-1", SessionID: "architect", RunID: "build-1", UnitID: "plan", Role: "architect", Tier: "strong", ClaimedAt: at("2026-01-01T00:00:00Z"), ClosedAt: at("2026-01-01T00:10:00Z")},
		{ID: "implement-1", SessionID: "worker", RunID: "build-1", UnitID: "storage", Role: "backend", Tier: "cheap", ClaimedAt: at("2026-01-01T00:10:00Z"), ClosedAt: at("2026-01-01T00:20:00Z")},
		{ID: "implement-2", SessionID: "worker", RunID: "build-1", UnitID: "storage", Role: "backend", Tier: "cheap", ClaimedAt: at("2026-01-01T00:20:00Z"), ClosedAt: at("2026-01-01T00:30:00Z")},
		{ID: "integrate-silent", SessionID: "integrator", RunID: "build-1", UnitID: "integrate", Role: "integrator", Tier: "cheap", ClaimedAt: at("2026-01-01T00:30:00Z"), ClosedAt: at("2026-01-01T00:40:00Z")},
		{ID: "review-attempt", SessionID: "reviewer", RunID: "review-1", UnitID: "review", Role: "reviewer", Tier: "standard", ClaimedAt: at("2026-01-03T00:00:00Z"), ClosedAt: at("2026-01-03T00:10:00Z")},
	}
	if err := s.RecordAttempts(ctx, attempts); err != nil {
		t.Fatal(err)
	}
	records := []UsageRecord{
		{SessionID: "architect", SourceRef: "one", AttemptID: "plan-1", RunID: "build-1", UnitID: "plan", Role: "architect", Harness: "claude", Model: "strong-model", Tier: "strong", Input: 100, Output: 10, OccurredAt: at("2026-01-01T00:02:00Z")},
		{SessionID: "worker", SourceRef: "one", AttemptID: "implement-1", RunID: "build-1", UnitID: "storage", Role: "backend", Harness: "codex", Model: "cheap-model", Tier: "cheap", Input: 10, Output: 3, CacheRead: 2, OccurredAt: at("2026-01-01T00:12:00Z")},
		{SessionID: "worker", SourceRef: "two", AttemptID: "implement-2", RunID: "build-1", UnitID: "storage", Role: "backend", Harness: "codex", Model: "cheap-model", Tier: "cheap", Input: 5, Output: 1, OccurredAt: at("2026-01-01T00:25:00Z")},
		{SessionID: "reviewer", SourceRef: "one", AttemptID: "review-attempt", RunID: "review-1", UnitID: "review", Role: "reviewer", Harness: "claude", Model: "cheap-model", Tier: "standard", Input: 20, Output: 5, OccurredAt: at("2026-01-03T00:02:00Z")},
		{SessionID: "legacy", SourceRef: "one", RunID: "build-1", UnitID: "legacy-test", Role: "tester", Harness: "claude", Model: "unknown-model", Input: 7, OccurredAt: at("2026-01-01T00:45:00Z")},
		{SessionID: "orphan", SourceRef: "one", Harness: "codex", Model: "cheap-model", Input: 9, OccurredAt: at("2026-01-04T00:00:00Z")},
	}
	// A replay must not create another execution's worth of usage.
	for i := 0; i < 2; i++ {
		if err := s.RecordUsage(ctx, records); err != nil {
			t.Fatal(err)
		}
	}
	prices := []apigen.ModelPrice{
		{Model: "strong-model", Input: "2", Output: "4", CacheRead: "0.2", CacheWrite: "2.5"},
		{Model: "cheap-model", Input: "1", Output: "2", CacheRead: "0.1", CacheWrite: "1.25"},
	}
	report, err := s.UsageReport(ctx, "", prices)
	if err != nil {
		t.Fatal(err)
	}
	if len(report.Formulas) != 2 || report.Unattributed.Tokens != 9 || report.Unattributed.Observations != 1 {
		t.Fatalf("overview: %+v", report)
	}
	pipeline := report.Formulas[0]
	if pipeline.Formula != "pipeline" || pipeline.Runs != 2 || pipeline.MeasuredRuns != 1 || pipeline.MissingTelemetryRuns != 1 ||
		pipeline.Usage.Tokens != 138 || pipeline.Usage.Unpriced != 1 || pipeline.Usage.CostMicrousd != nil ||
		pipeline.ElapsedSeconds != 5400 || pipeline.HandoffWaitSeconds != 540 || pipeline.ExecutionSeconds != 1260 ||
		pipeline.UnmeasuredHandoffs != 2 || pipeline.UnmeasuredExecutions != 2 || len(pipeline.Executions) != 2 {
		t.Fatalf("pipeline: %+v", pipeline)
	}
	witness := report.Formulas[1]
	if witness.Formula != "witness" || witness.Usage.Tokens != 25 || witness.Usage.CostMicrousd == nil || *witness.Usage.CostMicrousd != 30 {
		t.Fatalf("witness: %+v", witness)
	}

	detail, err := s.UsageReport(ctx, "build-1", prices)
	if err != nil {
		t.Fatal(err)
	}
	if detail.Execution == nil || len(detail.Execution.Agents) != 5 {
		t.Fatalf("drilldown: %+v", detail.Execution)
	}
	var agentTokens, attemptsForStorage int
	var silent *apigen.AgentUsage
	for i := range detail.Execution.Agents {
		agent := &detail.Execution.Agents[i]
		agentTokens += int(agent.Usage.Tokens)
		if agent.UnitId == "storage" {
			attemptsForStorage++
		}
		if agent.AttemptId == "integrate-silent" {
			silent = agent
		}
		if agent.AttemptId == "implement-1" && (agent.HandoffWaitSeconds == nil || *agent.HandoffWaitSeconds != 120 || agent.ExecutionSeconds == nil || *agent.ExecutionSeconds != 480) {
			t.Fatalf("first implementation timing: %+v", agent)
		}
	}
	if agentTokens != int(detail.Execution.Usage.Tokens) || attemptsForStorage != 2 {
		t.Fatalf("agent totals or retries do not reconcile: %+v", detail.Execution)
	}
	if silent == nil || silent.TelemetryStatus != apigen.TelemetryMissing || silent.Usage.Observations != 0 || silent.HandoffWaitSeconds != nil {
		t.Fatalf("silent attempt: %+v", silent)
	}
	if _, err := s.UsageReport(ctx, "missing", prices); !errors.Is(err, ErrUsageRun) {
		t.Fatalf("unknown execution: %v", err)
	}
}

func TestUsageReportSeparatesModelsWithinOneAttempt(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	if _, err := s.DB.Exec(`INSERT INTO runs(id,formula,started_at,finished_at) VALUES ('r','build','2026-01-01T00:00:00Z','2026-01-01T00:10:00Z')`); err != nil {
		t.Fatal(err)
	}
	claimed := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	closed := claimed.Add(10 * time.Minute)
	if err := s.RecordAttempts(ctx, []UsageAttempt{{ID: "a", SessionID: "s", RunID: "r", UnitID: "u", Role: "solo", ClaimedAt: claimed, ClosedAt: closed}}); err != nil {
		t.Fatal(err)
	}
	records := []UsageRecord{
		{SessionID: "s", SourceRef: "1", AttemptID: "a", RunID: "r", UnitID: "u", Role: "solo", Harness: "codex", Model: "first", Input: 3, OccurredAt: claimed.Add(time.Minute)},
		{SessionID: "s", SourceRef: "2", AttemptID: "a", RunID: "r", UnitID: "u", Role: "solo", Harness: "codex", Model: "fallback", Input: 4, OccurredAt: claimed.Add(2 * time.Minute)},
	}
	if err := s.RecordUsage(ctx, records); err != nil {
		t.Fatal(err)
	}
	report, err := s.UsageReport(ctx, "r", nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(report.Execution.Agents) != 2 || report.Execution.Usage.Tokens != 7 || report.Execution.HandoffWaitSeconds != 60 || report.Execution.ExecutionSeconds != 540 {
		t.Fatalf("model fallback double counted timing: %+v", report.Execution)
	}
}

func TestUsageReportIncludesCodeReviewAndManualQA(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	_, err := s.DB.Exec(`INSERT INTO runs(id,title,formula,started_at,finished_at) VALUES
		('qa-1','QA export','bulletfarm-qa','2026-01-01T00:00:00Z','2026-01-01T00:20:00Z');
		INSERT INTO reviews(id,repository,change_number,reviewed_at,convoy_id) VALUES
		('review-record','example/project',17,'2026-01-02T00:10:00Z','review-run');
		INSERT INTO token_usage(session_id,source_ref,run_id,unit_id,role,model,input_tokens,occurred_at) VALUES
		('planner','response','qa-1','qa-plan','qa-planner','known',4,'2026-01-01T00:01:00Z'),
		('qa','response','qa-1','qa','manual-qa','known',8,'2026-01-01T00:02:00Z'),
		('design','response','qa-1','design','design-reviewer','known',16,'2026-01-01T00:03:00Z'),
		('security','response','review-record','security','review-security','known',32,'2026-01-02T00:04:00Z')`)
	if err != nil {
		t.Fatal(err)
	}
	report, err := s.UsageReport(ctx, "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(report.Formulas) != 2 || report.Unattributed.Observations != 0 {
		t.Fatalf("track executions became unattributed: %+v", report)
	}
	for _, formula := range report.Formulas {
		switch formula.Formula {
		case "bulletfarm-qa":
			if formula.Usage.Tokens != 28 || formula.Runs != 1 || formula.MeasuredRuns != 1 {
				t.Fatalf("Manual QA execution: %+v", formula)
			}
		case "Code Review":
			if formula.Usage.Tokens != 32 || formula.Runs != 1 || formula.MeasuredRuns != 1 || formula.ElapsedSeconds != 0 || formula.UnmeasuredElapsedRuns != 1 {
				t.Fatalf("Code Review execution: %+v", formula)
			}
		default:
			t.Fatalf("unexpected formula: %+v", formula)
		}
	}
}
