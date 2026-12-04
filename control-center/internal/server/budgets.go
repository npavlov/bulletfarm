package server

import (
	"context"
	"errors"
	"github.com/npavlov/bulletfarm/control-center/internal/budget"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
)

func (a *api) budgetMeters(ctx context.Context, run string) ([]apigen.BudgetMeter, error) {
	usage, ok := a.store.(budget.Usage)
	if !ok {
		return nil, errors.New("usage store unavailable")
	}
	return budget.Meters(ctx, usage, a.network, run)
}

func (a *api) GetBudgets(ctx context.Context, req apigen.GetBudgetsRequestObject) (apigen.GetBudgetsResponseObject, error) {
	rows, err := a.budgetMeters(ctx, req.Params.Run)
	if errors.Is(err, config.ErrBudget) {
		return apigen.GetBudgets400JSONResponse{InvalidBudgetJSONResponse: apigen.InvalidBudgetJSONResponse{Error: "bad_request", Message: err.Error()}}, nil
	}
	return apigen.GetBudgets200JSONResponse(rows), err
}

func (a *api) SetBudget(ctx context.Context, req apigen.SetBudgetRequestObject) (apigen.SetBudgetResponseObject, error) {
	if req.Body == nil {
		return apigen.SetBudget400JSONResponse{InvalidBudgetJSONResponse: apigen.InvalidBudgetJSONResponse{Error: "bad_request", Message: "Supply a budget change."}}, nil
	}
	err := a.network.SaveBudget(*req.Body)
	if errors.Is(err, config.ErrBudget) {
		return apigen.SetBudget400JSONResponse{InvalidBudgetJSONResponse: apigen.InvalidBudgetJSONResponse{Error: "bad_request", Message: err.Error()}}, nil
	}
	if err != nil {
		return nil, err
	}
	select {
	case a.budgetChanged <- struct{}{}:
	default:
	}
	rows, err := a.budgetMeters(ctx, req.Body.Run)
	return apigen.SetBudget200JSONResponse(rows), err
}
