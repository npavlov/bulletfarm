package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) ListQaOrders(ctx context.Context, req apigen.ListQaOrdersRequestObject) (apigen.ListQaOrdersResponseObject, error) {
	orders, err := a.source.ListQaOrders(ctx)
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.ListQaOrders502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	if len(orders) == 0 {
		return apigen.ListQaOrders200JSONResponse{Orders: orders}, nil
	}
	runs, unavailable := a.runsByName(ctx, "qa")
	for i := range orders {
		orders[i].LastActivityAt, orders[i].LastOutcome, orders[i].LastRunId = livestate.LastActivity(runs[orders[i].Name])
	}
	return apigen.ListQaOrders200JSONResponse{Orders: orders, ActivityUnavailable: unavailable}, nil
}

func (a *api) CreateQaOrder(ctx context.Context, req apigen.CreateQaOrderRequestObject) (apigen.CreateQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "create", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.CreateQaOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.CreateQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.CreateQaOrder204Response{}, err
}

func (a *api) EditQaOrder(ctx context.Context, req apigen.EditQaOrderRequestObject) (apigen.EditQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "edit", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.EditQaOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.EditQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.EditQaOrder204Response{}, err
}

func (a *api) RemoveQaOrder(ctx context.Context, req apigen.RemoveQaOrderRequestObject) (apigen.RemoveQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "remove", req.Name, nil)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.RemoveQaOrder400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.RemoveQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.RemoveQaOrder204Response{}, err
}

func (a *api) SetQaOrderEnabled(ctx context.Context, req apigen.SetQaOrderEnabledRequestObject) (apigen.SetQaOrderEnabledResponseObject, error) {
	if req.Body == nil || req.Body.Enabled == nil {
		return apigen.SetQaOrderEnabled400JSONResponse{Error: "bad_request", Message: "Specify enabled."}, nil
	}
	action := "disable"
	if *req.Body.Enabled {
		action = "enable"
	}
	err := a.source.ChangeQaOrder(ctx, action, req.Name, nil)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.SetQaOrderEnabled400JSONResponse{Error: "invalid_order", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SetQaOrderEnabled502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SetQaOrderEnabled204Response{}, err
}
