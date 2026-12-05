package store

import (
	"context"
	"time"
)

// BudgetUsage reads a consistent snapshot of the named run's lifetime spend,
// all city usage today and the Code Review subset of today's usage. Days are UTC.
func (s *Store) BudgetUsage(ctx context.Context, run string, now time.Time) (runTokens, dayTokens, witnessTokens int64, err error) {
	start := now.UTC().Truncate(24 * time.Hour)
	query := `WITH ` + witnessConvoys + `, included AS (
		SELECT u.run_id, u.occurred_at>=? AND u.occurred_at<? today,
		w.convoy IS NOT NULL OR role GLOB 'review-*' OR role GLOB 'reviewer*' review,
		input_tokens+output_tokens+cache_read_tokens+cache_write_tokens tokens
		FROM token_usage u LEFT JOIN witness w ON w.convoy=u.run_id
		WHERE (u.run_id=? AND ?<>'') OR (u.occurred_at>=? AND u.occurred_at<?)
	) SELECT coalesce(sum(tokens) FILTER (WHERE run_id=? AND ?<>''),0),
		coalesce(sum(tokens) FILTER (WHERE today),0),coalesce(sum(tokens) FILTER (WHERE today AND review),0) FROM included`
	from, to := start.Format(time.DateOnly), start.AddDate(0, 0, 1).Format(time.DateOnly)
	err = s.DB.QueryRowContext(ctx, query, from, to, run, run, from, to, run, run).Scan(&runTokens, &dayTokens, &witnessTokens)
	return
}
