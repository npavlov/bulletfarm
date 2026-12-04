package livestate

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ListReviewOrders reads the pack's validated watch list. It includes the
// disabled watches which the engine omits from its scheduled order list.
func (c *Client) ListReviewOrders(ctx context.Context) ([]apigen.ReviewOrder, error) {
	const op = "gc bulletfarm order list"
	var result struct {
		Orders []struct {
			apigen.ReviewOrder
			Reason string `json:"pause_reason"`
		} `json:"orders"`
	}
	if err := c.runJSON(ctx, op, &result, "bulletfarm", "order", "list", "--json"); err != nil {
		return nil, err
	}
	if result.Orders == nil {
		return nil, asUpstream(op, errors.New("missing orders array"))
	}
	orders := make([]apigen.ReviewOrder, 0, len(result.Orders))
	for _, row := range result.Orders {
		order := row.ReviewOrder
		order.PauseReason = row.Reason
		orders = append(orders, order)
	}
	return orders, nil
}
