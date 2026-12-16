package server

import (
	"context"
	"errors"
	"strconv"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// checksSource reads the project's CI results from the forge.
type checksSource interface {
	RunChecks(context.Context, string) (apigen.RunChecks, error)
	FinishedRunChecks(context.Context) (apigen.RunChecksList, error)
}

func (a *api) GetRunChecks(ctx context.Context, req apigen.GetRunChecksRequestObject) (apigen.GetRunChecksResponseObject, error) {
	source, ok := a.source.(checksSource)
	if !ok {
		return nil, errors.New("check results unavailable")
	}
	checks, err := a.runChecks.get(ctx, req.RunId, req.Params.Refresh, func(ctx context.Context) (apigen.RunChecks, error) {
		return source.RunChecks(ctx, req.RunId)
	})
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetRunChecks404JSONResponse{Error: "not_found", Message: "No run with id " + strconv.Quote(req.RunId) + "."}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.GetRunChecks502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.GetRunChecks200JSONResponse(checks), err
}

func (a *api) ListRunChecks(ctx context.Context, _ apigen.ListRunChecksRequestObject) (apigen.ListRunChecksResponseObject, error) {
	source, ok := a.source.(checksSource)
	if !ok {
		return nil, errors.New("check results unavailable")
	}
	list, err := a.listChecks.get(ctx, "", false, source.FinishedRunChecks)
	if e, ok := upstream(err); ok {
		return apigen.ListRunChecks502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ListRunChecks200JSONResponse(list), err
}
