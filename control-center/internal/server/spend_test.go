package server

import (
	"context"
	"encoding/json"
	"net/http"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// An active run's crew usage is reported under the formulas it ran in and
// titled from live state, not left unattributed until the run finishes.
func TestUsageReportAPIIncludesActiveRuns(t *testing.T) {
	ctx := context.Background()
	s, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	claimed := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	if err := s.RecordAttempts(ctx, []store.UsageAttempt{{ID: "unit", SessionID: "security", RunID: "bf-run-1", UnitID: "filter",
		Role: "security", Formula: "bulletfarm-unit-tested", ClaimedAt: claimed}}); err != nil {
		t.Fatal(err)
	}
	if err := s.RecordUsage(ctx, []store.UsageRecord{{SessionID: "security", SourceRef: "response", AttemptID: "unit", RunID: "bf-run-1",
		UnitID: "filter", Role: "security", Harness: "claude", Model: "model", Input: 9, OccurredAt: claimed.Add(time.Minute)}}); err != nil {
		t.Fatal(err)
	}
	srv, _ := newServer(t, newFake(), s)
	var report apigen.UsageReport
	if code := getJSON(t, srv.URL+"/api/v1/usage/report", &report); code != 200 || len(report.Formulas) != 1 || report.Unattributed.Tokens != 0 {
		t.Fatalf("report: %d %+v", code, report)
	}
	formula := report.Formulas[0]
	if formula.Formula != "bulletfarm-unit-tested" || formula.Usage.Tokens != 9 || len(formula.Executions) != 1 ||
		formula.Executions[0].RunId != "bf-run-1" || formula.Executions[0].Title != "Add a health page" {
		t.Fatalf("formula: %+v", formula)
	}
	if code := getJSON(t, srv.URL+"/api/v1/usage/report?run=bf-run-1", &report); code != 200 || report.Execution == nil ||
		report.Execution.Formula != "bulletfarm-unit-tested" || report.Execution.Agents[0].Formula != "bulletfarm-unit-tested" {
		t.Fatalf("execution: %d %+v", code, report.Execution)
	}
	var spend []apigen.UsageGroup
	if code := getJSON(t, srv.URL+"/api/v1/usage?group=run", &spend); code != 200 || len(spend) != 1 || spend[0].Label != "Add a health page" {
		t.Fatalf("spend by run: %d %+v", code, spend)
	}
}

func TestUsageReportAPI(t *testing.T) {
	ctx := context.Background()
	s, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.DB.Exec(`INSERT INTO runs(id,title,formula,started_at,finished_at) VALUES ('run-a','Example','build','2026-01-01T00:00:00Z','2026-01-01T00:10:00Z')`); err != nil {
		t.Fatal(err)
	}
	if err := s.RecordUsage(ctx, []store.UsageRecord{{SessionID: "session", SourceRef: "response", RunID: "run-a", UnitID: "unit", Role: "solo",
		Harness: "codex", Model: "model", Input: 4, Output: 2, OccurredAt: time.Date(2026, 1, 1, 0, 1, 0, 0, time.UTC)}}); err != nil {
		t.Fatal(err)
	}
	srv, _ := newServer(t, newFake(), s)
	var report apigen.UsageReport
	if code := getJSON(t, srv.URL+"/api/v1/usage/report?run=run-a", &report); code != 200 || report.Execution == nil ||
		report.Execution.Usage.Tokens != 6 || report.Execution.Agents[0].Harness != "codex" || len(report.Formulas) != 1 {
		t.Fatalf("report: %d %+v", code, report)
	}
	response, err := http.Get(srv.URL + "/api/v1/usage/report")
	if err != nil {
		t.Fatal(err)
	}
	var raw map[string]json.RawMessage
	if err := json.NewDecoder(response.Body).Decode(&raw); err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if _, present := raw["execution"]; present {
		t.Fatal("overview included an empty execution")
	}
	var problem apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/usage/report?run=missing", &problem); code != 404 || !strings.Contains(problem.Message, "missing") {
		t.Fatalf("missing execution: %d %+v", code, problem)
	}
}
