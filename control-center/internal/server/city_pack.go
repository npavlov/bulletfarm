package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// cityPackSource moves the city to the installed pack through the installed CLI.
type cityPackSource interface {
	CityPack(ctx context.Context) (apigen.CityPack, error)
	UpgradeCity(ctx context.Context, force bool) (apigen.CityUpgrade, error)
}

func (a *api) GetCityPack(ctx context.Context, _ apigen.GetCityPackRequestObject) (apigen.GetCityPackResponseObject, error) {
	source, ok := a.source.(cityPackSource)
	if !ok {
		return nil, errors.New("city pack unavailable")
	}
	pack, err := source.CityPack(ctx)
	if e, ok := upstream(err); ok {
		return apigen.GetCityPack502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.GetCityPack200JSONResponse(pack), err
}

func (a *api) UpgradeCity(ctx context.Context, req apigen.UpgradeCityRequestObject) (apigen.UpgradeCityResponseObject, error) {
	source, ok := a.source.(cityPackSource)
	if !ok {
		return nil, errors.New("city upgrade unavailable")
	}
	result, err := source.UpgradeCity(ctx, req.Body != nil && req.Body.Force)
	a.rigs.invalidate()
	if errors.Is(err, livestate.ErrCityUpgrade) {
		return apigen.UpgradeCity409JSONResponse(actionProblem("city_upgrade_refused", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.UpgradeCity502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.UpgradeCity200JSONResponse(result), err
}
