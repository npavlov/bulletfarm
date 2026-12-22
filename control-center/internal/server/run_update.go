package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type runUpdater interface {
	RunUpdateStatus(context.Context, string) (apigen.RunUpdateStatus, error)
	UpdateRun(context.Context, string) (apigen.RunUpdateResult, error)
}

func (a *api) GetRunUpdate(ctx context.Context, req apigen.GetRunUpdateRequestObject) (apigen.GetRunUpdateResponseObject, error) {
	source, ok := a.source.(runUpdater)
	if !ok {
		return nil, errors.New("run update unavailable")
	}
	status, err := a.runUpdates.get(ctx, req.RunId, req.Params.Refresh, func(ctx context.Context) (apigen.RunUpdateStatus, error) {
		return source.RunUpdateStatus(ctx, req.RunId)
	})
	// Only an answer that places a finished run is kept: an open run finishes
	// at any moment, and what could not be read is asked again.
	if err == nil && status.Behind == nil {
		a.runUpdates.forget(req.RunId)
	}
	if errors.Is(err, livestate.ErrRunUpdate) {
		return apigen.GetRunUpdate409JSONResponse(actionProblem("update_unavailable", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.GetRunUpdate502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.GetRunUpdate200JSONResponse(status), err
}

func (a *api) UpdateRun(ctx context.Context, req apigen.UpdateRunRequestObject) (apigen.UpdateRunResponseObject, error) {
	source, ok := a.source.(runUpdater)
	if !ok {
		return nil, errors.New("run update unavailable")
	}
	result, err := source.UpdateRun(ctx, req.RunId)
	a.runUpdates.forget(req.RunId)
	if errors.Is(err, livestate.ErrRunUpdate) {
		return apigen.UpdateRun409JSONResponse(actionProblem("update_refused", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.UpdateRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.UpdateRun200JSONResponse(result), err
}
