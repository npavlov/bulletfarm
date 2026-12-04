package server

import (
	"context"
	"errors"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
)

func (a *api) budgetMeters(ctx context.Context, run string) ([]apigen.BudgetMeter, error) {
	s, ok := a.store.(interface {
		BudgetUsage(context.Context, string, time.Time) (int64, int64, int64, error)
	})
	if !ok {
		return nil, errors.New("usage store unavailable")
	}
	r, d, w, err := s.BudgetUsage(ctx, run, time.Now())
	if err != nil {
		return nil, err
	}
	meters := []apigen.BudgetMeter{{Scope: "run", Run: run, Used: r}, {Scope: "day", Used: d}, {Scope: "witness", Used: w}}
	for i := range meters {
		m := &meters[i]
		m.Limit, m.Override, err = a.network.BudgetLimit(string(m.Scope), m.Run)
		if err != nil {
			return nil, err
		}
		switch {
		case m.Limit == 0:
			m.Status = "unlimited"
		case m.Used >= m.Limit:
			m.Status = "exhausted"
		case m.Used >= m.Limit-m.Limit/5:
			m.Status = "warning"
		default:
			m.Status = "ok"
		}
	}
	return meters, nil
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
	rows, err := a.budgetMeters(ctx, req.Body.Run)
	return apigen.SetBudget200JSONResponse(rows), err
}
