package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func (a *api) GetUsage(ctx context.Context, req apigen.GetUsageRequestObject) (apigen.GetUsageResponseObject, error) {
	s, ok := a.store.(interface {
		Usage(context.Context, string, string, []apigen.ModelPrice) ([]apigen.UsageGroup, error)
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
	rows, err := s.Usage(ctx, group, req.Params.Run, prices)
	if errors.Is(err, store.ErrUsageGroup) {
		return apigen.GetUsage400JSONResponse{Error: "bad_request", Message: err.Error()}, nil
	}
	return apigen.GetUsage200JSONResponse(rows), err
}
