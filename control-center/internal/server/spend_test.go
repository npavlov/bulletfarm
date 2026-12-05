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
