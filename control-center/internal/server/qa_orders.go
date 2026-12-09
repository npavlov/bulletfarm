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
	return apigen.ListQaOrders200JSONResponse{Orders: orders, ActivityUnavailable: unavailable, Halted: a.cityHalt(ctx)}, nil
}

func (a *api) CreateQaOrder(ctx context.Context, req apigen.CreateQaOrderRequestObject) (apigen.CreateQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "create", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.CreateQaOrder400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.CreateQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.CreateQaOrder204Response{}, err
}

func (a *api) EditQaOrder(ctx context.Context, req apigen.EditQaOrderRequestObject) (apigen.EditQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "edit", req.Name, req.Body)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.EditQaOrder400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.EditQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.EditQaOrder204Response{}, err
}

func (a *api) RemoveQaOrder(ctx context.Context, req apigen.RemoveQaOrderRequestObject) (apigen.RemoveQaOrderResponseObject, error) {
	err := a.source.ChangeQaOrder(ctx, "remove", req.Name, nil)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.RemoveQaOrder400JSONResponse(actionProblem("invalid_order", err)), nil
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
		return apigen.SetQaOrderEnabled400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SetQaOrderEnabled502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SetQaOrderEnabled204Response{}, err
}

// VerifyQaOrder is the automation's dry run: nothing is started or written.
func (a *api) VerifyQaOrder(ctx context.Context, req apigen.VerifyQaOrderRequestObject) (apigen.VerifyQaOrderResponseObject, error) {
	source, ok := a.source.(interface {
		VerifyQaOrder(context.Context, string, *apigen.QaOrderSettings) (apigen.QaOrderVerifyResult, error)
	})
	if !ok {
		return nil, errors.New("QA automation dry run unavailable")
	}
	var settings *apigen.QaOrderSettings
	if req.Body != nil {
		settings = req.Body.Settings
	}
	result, err := source.VerifyQaOrder(ctx, req.Name, settings)
	if errors.Is(err, livestate.ErrInvalidQaOrder) {
		return apigen.VerifyQaOrder400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if errors.Is(err, livestate.ErrQaVerifyFailed) {
		return apigen.VerifyQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(actionProblem("verify_failed", err))}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.VerifyQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.VerifyQaOrder200JSONResponse(result), err
}
