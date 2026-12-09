package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// effortFixture records one attempt whose responses ran at two efforts, one
// response without a recorded effort, and another session's response.
func effortFixture(t *testing.T) *Store {
	t.Helper()
	ctx := context.Background()
	s := openTemp(t)
	if _, err := s.DB.Exec(`INSERT INTO runs(id,formula,started_at,finished_at) VALUES ('r','build','2026-01-01T00:00:00Z','2026-01-01T00:10:00Z')`); err != nil {
		t.Fatal(err)
	}
	claimed := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	if err := s.RecordAttempts(ctx, []UsageAttempt{{ID: "a", SessionID: "s", RunID: "r", UnitID: "u", Role: "solo", ClaimedAt: claimed, ClosedAt: claimed.Add(10 * time.Minute)}}); err != nil {
		t.Fatal(err)
	}
	records := []UsageRecord{
		{SessionID: "s", SourceRef: "1", AttemptID: "a", RunID: "r", UnitID: "u", Role: "solo", Harness: "claude", Model: "fixture-large", Effort: "high", Input: 3, OccurredAt: claimed.Add(time.Minute)},
		{SessionID: "s", SourceRef: "2", AttemptID: "a", RunID: "r", UnitID: "u", Role: "solo", Harness: "claude", Model: "fixture-large", Effort: "low", Input: 4, OccurredAt: claimed.Add(2 * time.Minute)},
		{SessionID: "s", SourceRef: "3", AttemptID: "a", RunID: "r", UnitID: "u", Role: "solo", Harness: "claude", Model: "fixture-small", Input: 5, OccurredAt: claimed.Add(3 * time.Minute)},
		{SessionID: "other", SourceRef: "1", Harness: "codex", Model: "fixture-codex", Effort: "medium", Input: 6, OccurredAt: claimed.Add(4 * time.Minute)},
	}
	if err := s.RecordUsage(ctx, records); err != nil {
		t.Fatal(err)
	}
	// A replay that no longer reads an effort keeps the one recorded.
	replay := records[0]
	replay.Effort = ""
	if err := s.RecordUsage(ctx, []UsageRecord{replay}); err != nil {
		t.Fatal(err)
	}
	return s
}

func TestUsageGroupsAndFiltersByEffort(t *testing.T) {
	ctx := context.Background()
	s := effortFixture(t)
	for _, tc := range []struct {
		name, group string
		filter      UsageFilter
		want        map[string]int64
		labels      map[string]string
	}{
		{name: "by effort", group: "effort", want: map[string]int64{"high": 3, "low": 4, "": 5, "medium": 6},
			labels: map[string]string{"high": "high", "": "Not recorded"}},
		{name: "one effort by model", group: "model", filter: UsageFilter{Effort: "high"}, want: map[string]int64{"fixture-large": 3}},
		{name: "unrecorded effort", group: "model", filter: UsageFilter{Effort: UnrecordedEffort}, want: map[string]int64{"fixture-small": 5}},
		{name: "effort within a run", group: "effort", filter: UsageFilter{Run: "r", Effort: "low"}, want: map[string]int64{"low": 4}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rows, err := s.Usage(ctx, tc.group, tc.filter, nil)
			if err != nil || len(rows) != len(tc.want) {
				t.Fatalf("%+v %v", rows, err)
			}
			for _, row := range rows {
				if tokens, ok := tc.want[row.Key]; !ok || row.Tokens != tokens {
					t.Errorf("%q: %d tokens", row.Key, row.Tokens)
				}
				if label, ok := tc.labels[row.Key]; ok && row.Label != label {
					t.Errorf("%q: label %q, want %q", row.Key, row.Label, label)
				}
			}
		})
	}
	for _, bad := range []string{"High", "a b", "--all"} {
		if _, err := s.Usage(ctx, "model", UsageFilter{Effort: bad}, nil); !errors.Is(err, ErrUsageEffort) {
			t.Errorf("%q: %v", bad, err)
		}
	}
}

func TestUsageReportSeparatesEffortsWithinOneAttempt(t *testing.T) {
	s := effortFixture(t)
	report, err := s.UsageReport(context.Background(), "r", nil)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]int64{}
	for _, agent := range report.Execution.Agents {
		got[agent.Model+"/"+agent.Effort] = agent.Usage.Tokens
	}
	want := map[string]int64{"fixture-large/high": 3, "fixture-large/low": 4, "fixture-small/": 5}
	if len(got) != len(want) || report.Execution.Usage.Tokens != 12 || report.Execution.HandoffWaitSeconds != 60 || report.Execution.UnmeasuredHandoffs != 0 {
		t.Fatalf("agents %v, execution %+v", got, report.Execution)
	}
	for key, tokens := range want {
		if got[key] != tokens {
			t.Errorf("%s: %d tokens, want %d", key, got[key], tokens)
		}
	}
}

func TestRecordedSessionSettingsUseLatestResponse(t *testing.T) {
	s := effortFixture(t)
	got, err := s.RecordedSessionSettings(context.Background(), []string{"s", "other", "silent", "s"})
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]SessionSettings{"s": {Model: "fixture-small", Effort: "low"}, "other": {Model: "fixture-codex", Effort: "medium"}}
	if len(got) != len(want) || got["s"] != want["s"] || got["other"] != want["other"] {
		t.Fatalf("%+v", got)
	}
	if none, err := s.RecordedSessionSettings(context.Background(), nil); err != nil || len(none) != 0 {
		t.Fatalf("%+v %v", none, err)
	}
}

func TestOpenReadOnlyNeedsACurrentSchema(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "usage.db")
	if _, err := OpenReadOnly(ctx, path); err == nil {
		t.Fatal("opened a database that does not exist")
	}
	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.RecordUsage(ctx, []UsageRecord{{SessionID: "s", SourceRef: "1", Harness: "claude", Model: "fixture-large", Effort: "high", Input: 1, OccurredAt: time.Now()}}); err != nil {
		t.Fatal(err)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	ro, err := OpenReadOnly(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := ro.RecordedSessionSettings(ctx, []string{"s"}); err != nil || got["s"].Effort != "high" {
		t.Fatalf("%+v %v", got, err)
	}
	if _, err := ro.DB.Exec(`DELETE FROM token_usage`); err == nil {
		t.Fatal("a read-only store wrote")
	}
	if err := ro.Close(); err != nil {
		t.Fatal(err)
	}
	s, err = Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.Exec(`DELETE FROM schema_migrations WHERE version=(SELECT max(version) FROM schema_migrations)`); err != nil {
		t.Fatal(err)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	if ro, err := OpenReadOnly(ctx, path); err == nil {
		ro.Close()
		t.Fatal("opened a database older than this binary")
	}
}

func TestEffortMigrationRereadsFinalTranscripts(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "usage.db")
	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	modified := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	for _, imported := range []TranscriptImport{
		{SessionID: "ended", Path: "/transcripts/ended.jsonl", Size: 10, ModifiedAt: modified, Final: true},
		{SessionID: "live", Path: "/transcripts/live.jsonl", Size: 10, ModifiedAt: modified},
		{SessionID: "empty", Final: true},
	} {
		if err := s.RecordTranscriptImport(ctx, imported); err != nil {
			t.Fatal(err)
		}
	}
	body, err := os.ReadFile(filepath.Join("migrations", "0010_usage_effort.sql"))
	if err != nil {
		t.Fatal(err)
	}
	// Run the migration's data step on imports recorded as before it.
	_, step, found := strings.Cut(string(body), "\nUPDATE ")
	if !found {
		t.Fatal("the migration has no UPDATE step")
	}
	if _, err := s.DB.Exec("UPDATE " + step); err != nil {
		t.Fatal(err)
	}
	for id, reread := range map[string]bool{"ended": true, "live": false, "empty": false} {
		got, ok, err := s.TranscriptImported(ctx, id)
		if err != nil || !ok {
			t.Fatalf("%s: %v %v", id, ok, err)
		}
		if got.ModifiedAt.Equal(modified) == reread && id != "empty" {
			t.Errorf("%s: modified %v, reread %v", id, got.ModifiedAt, reread)
		}
	}
}
