package store

import (
	"context"
	"encoding/json"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

type ReviewHistoryEntry struct {
	ID, OrderName, Forge, Host, Repository, ReviewedAt, Verdict string
	ChangeNumber, FindingsCount                                 int
	Posted                                                      bool
	Lanes                                                       []string
	Tokens, CostMicrousd                                        *int64
}

// ReviewHistory groups usage by each completed review: its run is the review
// bead, the ID its usage is recorded under. An unpriced observation makes the total cost unknown for that review.
// A nonempty order keeps only the reviews that automation started.
func (s *Store) ReviewHistory(ctx context.Context, order string, limit, offset int, prices ...apigen.ModelPrice) ([]ReviewHistoryEntry, error) {
	rates, err := json.Marshal(prices)
	if err != nil {
		return nil, err
	}
	rows, err := s.DB.QueryContext(ctx, pricedUsage+`, page AS (
		SELECT * FROM reviews WHERE ?='' OR order_name=? ORDER BY julianday(coalesce(nullif(reviewed_at,''),recorded_at)) DESC,id DESC LIMIT ? OFFSET ?
	)
	SELECT r.id,r.order_name,r.forge,r.host,r.repository,r.change_number,r.verdict,r.findings_count,r.posted,coalesce(r.reviewed_at,''),r.lanes,
		sum(u.tokens), `+completeCost+`
	FROM page r LEFT JOIN priced u ON u.run_id=r.id
	GROUP BY r.id ORDER BY julianday(coalesce(nullif(r.reviewed_at,''),r.recorded_at)) DESC,r.id DESC`, string(rates), order, order, limit, offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := []ReviewHistoryEntry{}
	for rows.Next() {
		var e ReviewHistoryEntry
		var lanes string
		if err := rows.Scan(&e.ID, &e.OrderName, &e.Forge, &e.Host, &e.Repository, &e.ChangeNumber, &e.Verdict, &e.FindingsCount, &e.Posted,
			&e.ReviewedAt, &lanes, &e.Tokens, &e.CostMicrousd); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(lanes), &e.Lanes); err != nil {
			return nil, err
		}
		result = append(result, e)
	}
	return result, rows.Err()
}
