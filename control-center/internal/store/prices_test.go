package store

import (
	"context"
	"path/filepath"
	"testing"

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
