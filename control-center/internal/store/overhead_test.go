package store

import (
	"context"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// overheadFixture records run r's unit u: session s1 claimed only attempt a1,
// with one response before its claim and a closing turn after it; session s2
// claimed two attempts and left one response outside both; session s3 is not
// final yet (still live, or its claims were not all read).
func overheadFixture(t *testing.T) *Store {
	t.Helper()
	ctx := context.Background()
	s := openTemp(t)
	at := func(m int) time.Time { return time.Date(2026, 4, 1, 10, m, 0, 0, time.UTC) }
	if _, err := s.DB.Exec(`INSERT INTO runs(id,title,formula,started_at,finished_at) VALUES ('r','Example','bulletfarm-plan','2026-04-01T10:00:00Z','2026-04-01T11:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	if err := s.RecordAttempts(ctx, []UsageAttempt{
		{ID: "a1", SessionID: "s1", RunID: "r", UnitID: "u", Role: "backend", Tier: "standard", Formula: "bulletfarm-unit", ClaimedAt: at(1), ClosedAt: at(5)},
		{ID: "b1", SessionID: "s2", RunID: "r", UnitID: "u", Role: "tester", Tier: "standard", ClaimedAt: at(10), ClosedAt: at(12)},
		{ID: "b2", SessionID: "s2", RunID: "r", UnitID: "v", Role: "tester", Tier: "standard", ClaimedAt: at(20), ClosedAt: at(22)},
		{ID: "c1", SessionID: "s3", RunID: "r", UnitID: "u", Role: "backend", Tier: "standard", ClaimedAt: at(30)},
	}); err != nil {
		t.Fatal(err)
	}
	if err := s.RecordUsage(ctx, []UsageRecord{
		{SessionID: "s1", SourceRef: "start", Role: "backend", Harness: "claude", Model: "m", Input: 5, OccurredAt: at(0)},
		{SessionID: "s1", SourceRef: "work", RunID: "r", UnitID: "u", AttemptID: "a1", Role: "backend", Harness: "claude", Model: "m", Tier: "standard", Input: 100, OccurredAt: at(2)},
		{SessionID: "s1", SourceRef: "closing", Role: "backend", Harness: "claude", Model: "m", Output: 7, OccurredAt: at(6)},
		{SessionID: "s2", SourceRef: "between", Role: "tester", Harness: "claude", Model: "m", Input: 11, OccurredAt: at(15)},
		{SessionID: "s3", SourceRef: "early", Role: "backend", Harness: "claude", Model: "m", Input: 13, OccurredAt: at(29)},
	}); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"s1", "s2"} {
		if err := s.RecordTranscriptImport(ctx, TranscriptImport{SessionID: id, Path: "/transcripts/" + id, Final: true}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.RecordTranscriptImport(ctx, TranscriptImport{SessionID: "s3", Path: "/transcripts/s3"}); err != nil {
		t.Fatal(err)
	}
	moved, err := s.AttributeSessionOverhead(ctx)
	if err != nil || moved != 2 {
		t.Fatalf("moved %d responses: %v", moved, err)
	}
	// Deciding again changes nothing.
	if moved, err = s.AttributeSessionOverhead(ctx); err != nil || moved != 0 {
		t.Fatalf("moved %d responses again: %v", moved, err)
	}
	return s
}

func TestSessionOverheadGroupsAsItsOwnLine(t *testing.T) {
	ctx := context.Background()
	s := overheadFixture(t)
	defer s.Close()
	for _, tc := range []struct {
		group, run string
		want       []apigen.UsageGroup
	}{
		{"role", "r", []apigen.UsageGroup{{Key: "backend", Tokens: 100}, {Key: "backend", SessionOverhead: true, Tokens: 12}}},
		{"unit", "r", []apigen.UsageGroup{{Key: "u", Tokens: 100}, {Key: "u", SessionOverhead: true, Tokens: 12}}},
		// Other groupings count the overhead in the run's total.
		{"run", "", []apigen.UsageGroup{{Key: "r", Tokens: 112}, {Key: "", Tokens: 24}}},
		// Across runs, a role's unattributed responses join its claimed work.
		{"role", "", []apigen.UsageGroup{{Key: "backend", Tokens: 113}, {Key: "backend", SessionOverhead: true, Tokens: 12}, {Key: "tester", Tokens: 11}}},
	} {
		groups, err := s.Usage(ctx, tc.group, UsageFilter{Run: tc.run}, nil)
		if err != nil {
			t.Fatal(err)
		}
		got := make([]apigen.UsageGroup, 0, len(groups))
		for _, g := range groups {
			got = append(got, apigen.UsageGroup{Key: g.Key, SessionOverhead: g.SessionOverhead, Tokens: g.Tokens})
		}
		if len(got) != len(tc.want) {
			t.Fatalf("%s %q: %+v, want %+v", tc.group, tc.run, got, tc.want)
		}
		for i := range got {
			if got[i] != tc.want[i] {
				t.Fatalf("%s %q row %d: %+v, want %+v", tc.group, tc.run, i, got[i], tc.want[i])
			}
		}
	}
	if tokens, _, err := s.RunTokens(ctx, "r"); err != nil || tokens == nil || *tokens != 112 {
		t.Fatalf("run tokens: %v %v", tokens, err)
	}
}

func TestSessionOverheadInTheExecutionReport(t *testing.T) {
	ctx := context.Background()
	s := overheadFixture(t)
	defer s.Close()
	report, err := s.UsageReport(ctx, "r", nil)
	if err != nil {
		t.Fatal(err)
	}
	if report.Unattributed.Tokens != 24 {
		t.Fatalf("unattributed: %+v", report.Unattributed)
	}
	e := report.Execution
	if e == nil || e.Usage.Tokens != 112 {
		t.Fatalf("execution: %+v", e)
	}
	// a1's claimed row, then its overhead; b1, b2 and c1 had no response.
	if len(e.Agents) != 5 {
		t.Fatalf("agents: %+v", e.Agents)
	}
	work, overhead := e.Agents[0], e.Agents[1]
	if work.AttemptId != "a1" || work.SessionOverhead || work.Usage.Tokens != 100 || work.HandoffWaitSeconds == nil || *work.HandoffWaitSeconds != 60 {
		t.Fatalf("claimed work: %+v", work)
	}
	if overhead.AttemptId != "a1" || !overhead.SessionOverhead || overhead.Usage.Tokens != 12 || overhead.Formula != "bulletfarm-unit" ||
		overhead.ClaimedAt != "" || overhead.HandoffWaitSeconds != nil || overhead.ExecutionSeconds != nil ||
		overhead.FirstUsageAt != "2026-04-01T10:00:00Z" || overhead.LastUsageAt != "2026-04-01T10:06:00Z" {
		t.Fatalf("session overhead: %+v", overhead)
	}
	// Overhead times no handoff: a1's is measured, b1, b2 and c1 have none.
	if e.HandoffWaitSeconds != 60 || e.UnmeasuredHandoffs != 3 {
		t.Fatalf("handoffs %d, unmeasured %d", e.HandoffWaitSeconds, e.UnmeasuredHandoffs)
	}
}

// Recording a transcript again neither clears the overhead nor its run; a
// response matched to a claim on a later read is claimed work again.
func TestRecordUsageKeepsSessionOverhead(t *testing.T) {
	ctx := context.Background()
	s := overheadFixture(t)
	defer s.Close()
	at := time.Date(2026, 4, 1, 10, 0, 0, 0, time.UTC)
	if err := s.RecordUsage(ctx, []UsageRecord{
		{SessionID: "s1", SourceRef: "start", Role: "backend", Harness: "claude", Model: "m", Input: 5, OccurredAt: at},
		{SessionID: "s1", SourceRef: "closing", RunID: "r", UnitID: "u", AttemptID: "a1", Role: "backend", Harness: "claude", Model: "m", Output: 7, OccurredAt: at.Add(6 * time.Minute)},
	}); err != nil {
		t.Fatal(err)
	}
	var run string
	var overhead bool
	if err := s.DB.QueryRow(`SELECT run_id,overhead<>0 FROM token_usage WHERE source_ref='start'`).Scan(&run, &overhead); err != nil || run != "r" || !overhead {
		t.Fatalf("replayed overhead: %q %v %v", run, overhead, err)
	}
	if err := s.DB.QueryRow(`SELECT overhead<>0 FROM token_usage WHERE source_ref='closing'`).Scan(&overhead); err != nil || overhead {
		t.Fatalf("claimed response still overhead: %v %v", overhead, err)
	}
}
