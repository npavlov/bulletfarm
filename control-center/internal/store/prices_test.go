package store

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestHistoricalReviewRepricesAllTokenCategories(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	_, err = s.DB.Exec(`INSERT INTO reviews(id,convoy_id) VALUES('review','run');
		INSERT INTO token_usage(session_id,source_ref,run_id,model,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,occurred_at)
		VALUES('s','a','review','m',1,2,3,4,'2026-01-01'),('s','b','review','m',1,2,3,4,'2026-01-01')`)
	if err != nil {
		t.Fatal(err)
	}
	p := apigen.ModelPrice{Model: "m", Input: "1", Output: "2", CacheRead: "0.125", CacheWrite: "0.5"}
	for _, want := range []int64{15, 0} {
		rows, err := s.ReviewHistory(ctx, "", 10, 0, p)
		if err != nil || len(rows) != 1 {
			t.Fatalf("history: %v, %v", rows, err)
		}
		if amount := rows[0].CostMicrousd; amount == nil || *amount != want {
			t.Fatalf("cost %v, want %d", amount, want)
		}
		p.Input, p.Output, p.CacheRead, p.CacheWrite = "0", "0", "0", "0"
	}
}

// Harnesses keep the prompt cache for five minutes or an hour, at two prices.
// The report and the spend groups apply both, and leave a response unpriced
// when its cache duration was not recorded.
func TestOneHourCacheWritesHaveTheirOwnRate(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	at := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	hour := int64(30)
	if err := s.RecordUsage(ctx, []UsageRecord{{SessionID: "s", SourceRef: "a", RunID: "run", Harness: "claude", Model: "m", CacheRead: 1000, CacheWrite: 40, CacheWrite1h: &hour, OccurredAt: at}}); err != nil {
		t.Fatal(err)
	}
	price := apigen.ModelPrice{Model: "m", Input: "0", Output: "0", CacheRead: "0", CacheWrite: "5"}
	cost := func() (*int64, *int64) {
		t.Helper()
		report, err := s.UsageReport(ctx, "", []apigen.ModelPrice{price})
		if err != nil {
			t.Fatal(err)
		}
		reviews, err := s.ReviewHistory(ctx, "", 10, 0, price)
		if err != nil || len(reviews) != 1 {
			t.Fatalf("history: %v %v", reviews, err)
		}
		if len(report.Formulas) != 1 {
			t.Fatalf("formulas: %+v", report.Formulas)
		}
		return report.Formulas[0].Usage.CostMicrousd, reviews[0].CostMicrousd
	}
	if _, err := s.DB.Exec(`INSERT INTO reviews(id,convoy_id) VALUES('run','c')`); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		hourRate string
		want     int64
	}{{"", 200}, {"8", 10*5 + 30*8}} {
		price.CacheWrite1h = c.hourRate
		if report, review := cost(); report == nil || review == nil || *report != c.want || *review != c.want {
			t.Fatalf("one-hour rate %q: %v %v, want %d", c.hourRate, report, review, c.want)
		}
	}
	if total, cached, err := s.RunTokens(ctx, "run"); err != nil || total == nil || cached == nil || *total != 1040 || *cached != 1000 {
		t.Fatalf("run tokens: %v %v %v", total, cached, err)
	}
	if _, err := s.DB.Exec(`UPDATE token_usage SET cache_write_1h_tokens=NULL`); err != nil {
		t.Fatal(err)
	}
	if report, review := cost(); report != nil || review != nil {
		t.Fatalf("costed at a guess: %v %v", report, review)
	}
}
