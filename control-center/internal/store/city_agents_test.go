package store

import (
	"context"
	"testing"
	"time"
)

// The city's own agents are a line of their own, apart from usage whose run
// is not known, in run groups and in the formula report (bf-1rk.3.23).
func TestCityAgentsAreTheirOwnLine(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	defer s.Close()
	at := time.Date(2026, 4, 1, 10, 0, 0, 0, time.UTC)
	if err := s.RecordUsage(ctx, []UsageRecord{
		{SessionID: "dog", SourceRef: "1", Role: "bd.dog", Harness: "claude", Model: "m", Input: 400, OccurredAt: at},
		{SessionID: "lost", SourceRef: "1", Role: "solo", Harness: "claude", Model: "m", Input: 7, OccurredAt: at},
	}); err != nil {
		t.Fatal(err)
	}
	groups, err := s.Usage(ctx, "run", UsageFilter{}, nil)
	if err != nil || len(groups) != 2 {
		t.Fatalf("run groups %+v: %v", groups, err)
	}
	if g := groups[0]; g.Key != "" || g.Label != CityAgentsTrack || g.Track != CityAgentsTrack || g.Tokens != 400 {
		t.Fatalf("city agents %+v", g)
	}
	if g := groups[1]; g.Key != "" || g.Label != "Unattributed" || g.Tokens != 7 {
		t.Fatalf("unattributed %+v", g)
	}
	report, err := s.UsageReport(ctx, "", nil)
	if err != nil || report.CityAgents.Tokens != 400 || report.Unattributed.Tokens != 7 {
		t.Fatalf("report %+v: %v", report, err)
	}
}
