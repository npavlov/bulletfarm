package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
)

func (a *api) ListModelPrices(_ context.Context, _ apigen.ListModelPricesRequestObject) (apigen.ListModelPricesResponseObject, error) {
	prices, err := a.network.Prices()
	return apigen.ListModelPrices200JSONResponse(prices), err
}

func (a *api) SetModelPrice(_ context.Context, req apigen.SetModelPriceRequestObject) (apigen.SetModelPriceResponseObject, error) {
	if req.Body == nil {
		return apigen.SetModelPrice400JSONResponse{Error: "bad_request", Message: "Supply all four model rates."}, nil
	}
	err := a.network.SavePrice(*req.Body)
	if errors.Is(err, config.ErrPrice) {
		return apigen.SetModelPrice400JSONResponse{Error: "bad_request", Message: err.Error()}, nil
	}
	return apigen.SetModelPrice200JSONResponse(*req.Body), err
}
