package server

import (
	"context"
	"errors"
	"regexp"
	"slices"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// automationActivity is the part of the source that reads automation runs
// from the rig's beads, and runs a sweep now.
type automationActivity interface {
	AutomationRuns(ctx context.Context, kind string) (map[string][]apigen.AutomationRun, error)
	SweepOrder(ctx context.Context, kind, name string) (apigen.OrderSweepResult, error)
}

var qaOrderName = regexp.MustCompile(`^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$`)

// activityUnavailable is what the Rules table says when activity could not be read.
const activityUnavailable = "Last activity could not be read from the rig's beads."

// runsByName reads one kind's runs. A failure leaves activity out of the list
// rather than failing it: the automations themselves were read.
func (a *api) runsByName(ctx context.Context, kind string) (map[string][]apigen.AutomationRun, string) {
	source, ok := a.source.(automationActivity)
	if !ok {
		return nil, activityUnavailable
	}
	runs, err := source.AutomationRuns(ctx, kind)
	if err != nil {
		return nil, activityUnavailable
	}
	return runs, ""
}

func (a *api) SweepReviewOrder(ctx context.Context, req apigen.SweepReviewOrderRequestObject) (apigen.SweepReviewOrderResponseObject, error) {
	result, err := a.sweep(ctx, "review", req.Name)
	if errors.Is(err, livestate.ErrInvalidReviewOrder) || errors.Is(err, livestate.ErrUnknownOrder) {
		return apigen.SweepReviewOrder400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SweepReviewOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SweepReviewOrder200JSONResponse(result), err
}

func (a *api) SweepQaOrder(ctx context.Context, req apigen.SweepQaOrderRequestObject) (apigen.SweepQaOrderResponseObject, error) {
	result, err := a.sweep(ctx, "qa", req.Name)
	if errors.Is(err, livestate.ErrInvalidQaOrder) || errors.Is(err, livestate.ErrUnknownOrder) {
		return apigen.SweepQaOrder400JSONResponse(actionProblem("invalid_order", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SweepQaOrder502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SweepQaOrder200JSONResponse(result), err
}

func (a *api) sweep(ctx context.Context, kind, name string) (apigen.OrderSweepResult, error) {
	source, ok := a.source.(automationActivity)
	if !ok {
		return apigen.OrderSweepResult{}, errors.New("automation sweep unavailable")
	}
	return source.SweepOrder(ctx, kind, name)
}

func (a *api) ListQaOrderRuns(ctx context.Context, req apigen.ListQaOrderRunsRequestObject) (apigen.ListQaOrderRunsResponseObject, error) {
	limit := 50
	if req.Params.Limit != nil {
		limit = *req.Params.Limit
	}
	if limit < 1 || limit > 100 || !qaOrderName.MatchString(req.Name) {
		return apigen.ListQaOrderRuns400JSONResponse{Error: "bad_request", Message: "Use a qa- automation name and a limit from 1 to 100."}, nil
	}
	source, ok := a.source.(automationActivity)
	if !ok {
		return nil, errors.New("automation runs unavailable")
	}
	runs, err := source.AutomationRuns(ctx, "qa")
	if e, ok := upstream(err); ok {
		return apigen.ListQaOrderRuns502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	if err != nil {
		return nil, err
	}
	list := runs[req.Name]
	if len(list) == 0 {
		// A removed automation keeps its runs; one with no runs must exist.
		orders, err := a.source.ListQaOrders(ctx)
		if e, ok := upstream(err); ok {
			return apigen.ListQaOrderRuns502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		if err != nil {
			return nil, err
		}
		if !slices.ContainsFunc(orders, func(order apigen.QaOrder) bool { return order.Name == req.Name }) {
			return apigen.ListQaOrderRuns404JSONResponse{Error: "not_found", Message: "No automation named " + req.Name + "."}, nil
		}
	}
	if len(list) > limit {
		list = list[:limit]
	}
	if list == nil {
		list = []apigen.AutomationRun{}
	}
	return apigen.ListQaOrderRuns200JSONResponse{Runs: list}, nil
}
