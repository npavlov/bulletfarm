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
