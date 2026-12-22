package server

import (
	"context"
	"errors"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) ReworkRun(ctx context.Context, req apigen.ReworkRunRequestObject) (apigen.ReworkRunResponseObject, error) {
	if req.Body == nil {
		return apigen.ReworkRun409JSONResponse{Error: "invalid_rework", Message: "Supply rework feedback."}, nil
	}
	source, ok := a.source.(interface {
		ReworkRun(context.Context, string, apigen.ReworkRequest) (apigen.DesignActionResult, error)
	})
	if !ok {
		return nil, errors.New("rework unavailable")
	}
	result, err := source.ReworkRun(ctx, req.RunId, apigen.ReworkRequest(*req.Body))
	if err == nil {
		a.runChecks.forget(req.RunId)
		a.listChecks.forget("")
		a.runUpdates.forget(req.RunId)
	}
	if errors.Is(err, livestate.ErrRework) {
		return apigen.ReworkRun409JSONResponse(actionProblem("invalid_rework", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ReworkRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ReworkRun200JSONResponse(result), err
}
