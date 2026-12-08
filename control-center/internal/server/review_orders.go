package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/livestate"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func (a *api) ListReviewOrders(ctx context.Context, req apigen.ListReviewOrdersRequestObject) (apigen.ListReviewOrdersResponseObject, error) {
	orders, err := a.source.ListReviewOrders(ctx, req.Params.PausedOnly)
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.ListReviewOrders502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	// The paused banner polls every view; it needs no activity.
	if req.Params.PausedOnly || len(orders) == 0 {
		return apigen.ListReviewOrders200JSONResponse{Orders: orders}, nil
	}
	runs, unavailable := a.runsByName(ctx, "review")
	for i := range orders {
		orders[i].LastActivityAt, orders[i].LastOutcome, orders[i].LastRunId = livestate.LastActivity(runs[orders[i].Name])
	}
	return apigen.ListReviewOrders200JSONResponse{Orders: orders, ActivityUnavailable: unavailable}, nil
}

func (a *api) CreateReviewOrder(ctx context.Context, req apigen.CreateReviewOrderRequestObject) (apigen.CreateReviewOrderResponseObject, error) {
	err := a.source.ChangeReviewOrder(ctx, "create", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidReviewOrder) {
		return apigen.CreateReviewOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.CreateReviewOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.CreateReviewOrder204Response{}, err
}

func (a *api) EditReviewOrder(ctx context.Context, req apigen.EditReviewOrderRequestObject) (apigen.EditReviewOrderResponseObject, error) {
	err := a.source.ChangeReviewOrder(ctx, "edit", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidReviewOrder) {
		return apigen.EditReviewOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.EditReviewOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.EditReviewOrder204Response{}, err
}

func (a *api) RemoveReviewOrder(ctx context.Context, req apigen.RemoveReviewOrderRequestObject) (apigen.RemoveReviewOrderResponseObject, error) {
	err := a.source.ChangeReviewOrder(ctx, "remove", req.Name, nil)
	if errors.Is(err, livestate.ErrInvalidReviewOrder) {
		return apigen.RemoveReviewOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.RemoveReviewOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.RemoveReviewOrder204Response{}, err
}

func (a *api) SetReviewOrderEnabled(ctx context.Context, req apigen.SetReviewOrderEnabledRequestObject) (apigen.SetReviewOrderEnabledResponseObject, error) {
	if req.Body == nil || req.Body.Enabled == nil {
		return apigen.SetReviewOrderEnabled400JSONResponse{Error: "bad_request", Message: "Specify enabled."}, nil
	}
	action := "disable"
	if *req.Body.Enabled {
		action = "enable"
	}
	err := a.source.ChangeReviewOrder(ctx, action, req.Name, nil)
	if errors.Is(err, livestate.ErrInvalidReviewOrder) {
		return apigen.SetReviewOrderEnabled400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SetReviewOrderEnabled502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SetReviewOrderEnabled204Response{}, err
}
