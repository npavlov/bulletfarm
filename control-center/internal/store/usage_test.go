package store

import (
	"context"
	"testing"
	"time"
)

func TestUsageReplayKeepsAttributionAndCorrectsCounters(t *testing.T) {
	s := openTemp(t)
	ctx := context.Background()
	record := UsageRecord{SessionID: "s", SourceRef: "response", RunID: "r", UnitID: "u", Role: "implementer", Tier: "cheap", Model: "example-model", Harness: "claude", Input: 7, Output: 9, CacheRead: 2, CacheWrite: 3, OccurredAt: time.Now()}
	if err := s.RecordUsage(ctx, []UsageRecord{record}); err != nil {
		t.Fatal(err)
	}
	record.Tier, record.RunID = "", ""
	record.Output = 12
	if err := s.RecordUsage(ctx, []UsageRecord{record}); err != nil {
		t.Fatal(err)
	}
	record.SourceRef = "bad"
	record.Input = -1
	if err := s.RecordUsage(ctx, []UsageRecord{record}); err == nil {
		t.Fatal("negative count accepted")
	}
	var n, output int
	var tier, run string
	if err := s.DB.QueryRow("SELECT count(*),sum(output_tokens),max(tier),max(run_id) FROM token_usage").Scan(&n, &output, &tier, &run); err != nil || n != 1 || output != 12 || tier != "cheap" || run != "r" {
		t.Fatalf("replay: %d %d %q %q %v", n, output, tier, run, err)
	}
}

// A run's claimed steps are read oldest first, and only that run's.
func TestRunAttempts(t *testing.T) {
	s := openTemp(t)
	ctx := context.Background()
	at := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	if err := s.RecordAttempts(ctx, []UsageAttempt{
		{ID: "two", SessionID: "s2", RunID: "r", UnitID: "api", Role: "backend", ClaimedAt: at.Add(time.Hour)},
		{ID: "one", SessionID: "s1", RunID: "r", Role: "architect", ClaimedAt: at, ClosedAt: at.Add(time.Minute)},
		{ID: "other", SessionID: "s3", RunID: "r9", ClaimedAt: at},
	}); err != nil {
		t.Fatal(err)
	}
	got, err := s.RunAttempts(ctx, "r")
	if err != nil || len(got) != 2 || got[0].ID != "one" || !got[0].ClosedAt.Equal(at.Add(time.Minute)) || got[1].UnitID != "api" || !got[1].ClosedAt.IsZero() {
		t.Fatalf("attempts = %+v, %v", got, err)
	}
}
