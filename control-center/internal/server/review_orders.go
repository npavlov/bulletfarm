package server

import (
	"context"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func (a *api) ListReviewOrders(ctx context.Context, _ apigen.ListReviewOrdersRequestObject) (apigen.ListReviewOrdersResponseObject, error) {
	orders, err := a.source.ListReviewOrders(ctx)
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.ListReviewOrders502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	return apigen.ListReviewOrders200JSONResponse{Orders: orders}, nil
}
