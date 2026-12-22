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
		return apigen.SetModelPrice400JSONResponse{Error: "bad_request", Message: "Supply the model and its rates."}, nil
	}
	price := *req.Body
	// Rates a person sets are theirs: only confirming the published ones names a source.
	price.Source, price.AsOf = "", ""
	err := a.network.SavePrice(price)
	if errors.Is(err, config.ErrPrice) {
		return apigen.SetModelPrice400JSONResponse{Error: "bad_request", Message: err.Error()}, nil
	}
	return apigen.SetModelPrice200JSONResponse(price), err
}

// ListPublishedPrices compares the prices this version ships, each with its
// source and date, with the city's own. They apply once a person confirms them.
func (a *api) ListPublishedPrices(ctx context.Context, _ apigen.ListPublishedPricesRequestObject) (apigen.ListPublishedPricesResponseObject, error) {
	used := []string{}
	if s, ok := a.store.(interface {
		UsedModels(context.Context) ([]string, error)
	}); ok {
		var err error
		if used, err = s.UsedModels(ctx); err != nil {
			return nil, err
		}
	}
	offer, err := a.network.OfferPublishedPrices(used)
	return apigen.ListPublishedPrices200JSONResponse(offer), err
}

func (a *api) ConfirmPublishedPrices(_ context.Context, req apigen.ConfirmPublishedPricesRequestObject) (apigen.ConfirmPublishedPricesResponseObject, error) {
	if req.Body == nil || len(req.Body.Models) == 0 {
		return apigen.ConfirmPublishedPrices400JSONResponse{Error: "bad_request", Message: "Name the models whose published prices to save."}, nil
	}
	saved, err := a.network.SavePublishedPrices(req.Body.Models)
	if errors.Is(err, config.ErrPrice) {
		return apigen.ConfirmPublishedPrices400JSONResponse{Error: "bad_request", Message: err.Error()}, nil
	}
	return apigen.ConfirmPublishedPrices200JSONResponse(saved), err
}
