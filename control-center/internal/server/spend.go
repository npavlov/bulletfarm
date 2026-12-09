package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func (a *api) GetUsageReport(ctx context.Context, req apigen.GetUsageReportRequestObject) (apigen.GetUsageReportResponseObject, error) {
	s, ok := a.store.(interface {
		UsageReport(context.Context, string, []apigen.ModelPrice, ...store.ActiveRun) (apigen.UsageReport, error)
	})
	if !ok {
		return nil, errors.New("usage store unavailable")
	}
	prices, err := a.network.Prices()
	if err != nil {
		return nil, err
	}
	report, err := s.UsageReport(ctx, req.Params.Run, prices, a.activeRuns(ctx)...)
	if errors.Is(err, store.ErrUsageRun) {
		return apigen.GetUsageReport404JSONResponse{Error: "not_found", Message: "No formula execution with id " + req.Params.Run + "."}, nil
	}
	return apigen.GetUsageReport200JSONResponse(report), err
}

// activeRuns are the runs gc holds open, for the titles and starts of
// executions the history does not have yet. Their usage is reported from the
// claims that name them either way, so a failed read only loses the titles.
func (a *api) activeRuns(ctx context.Context) []store.ActiveRun {
	if a.source == nil {
		return nil
	}
	runs, err := a.source.ListRuns(ctx)
	if err != nil {
		return nil
	}
	active := make([]store.ActiveRun, 0, len(runs))
	for _, run := range runs {
		active = append(active, store.ActiveRun{ID: run.Id, Title: run.Title, StartedAt: run.CreatedAt})
	}
	return active
}

func (a *api) GetUsage(ctx context.Context, req apigen.GetUsageRequestObject) (apigen.GetUsageResponseObject, error) {
	s, ok := a.store.(interface {
		Usage(context.Context, string, store.UsageFilter, []apigen.ModelPrice) ([]apigen.UsageGroup, error)
	})
	if !ok {
		return nil, errors.New("usage store unavailable")
	}
	prices, err := a.network.Prices()
	if err != nil {
		return nil, err
	}
	group := string(req.Params.Group)
	if group == "" {
		group = "day"
	}
	rows, err := s.Usage(ctx, group, store.UsageFilter{Run: req.Params.Run, From: req.Params.From, To: req.Params.To, Effort: req.Params.Effort}, prices)
	if errors.Is(err, store.ErrUsageGroup) || errors.Is(err, store.ErrUsageRange) || errors.Is(err, store.ErrUsageEffort) {
		return apigen.GetUsage400JSONResponse{Error: "bad_request", Message: err.Error()}, nil
	}
	if err == nil && group == "run" {
		// A run still active is not in the history: name it as gc does.
		titles := map[string]string{}
		for i := range rows {
			if rows[i].Key != "" && rows[i].Label == rows[i].Key {
				if len(titles) == 0 {
					for _, run := range a.activeRuns(ctx) {
						titles[run.ID] = run.Title
					}
					titles[""] = ""
				}
				if title := titles[rows[i].Key]; title != "" {
					rows[i].Label = title
				}
			}
		}
	}
	return apigen.GetUsage200JSONResponse(rows), err
}
