package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) DispatchRun(ctx context.Context, req apigen.DispatchRunRequestObject) (apigen.DispatchRunResponseObject, error) {
	if req.Body == nil {
		return apigen.DispatchRun400JSONResponse{Error: "bad_request", Message: "A specification is required."}, nil
	}
	source, ok := a.source.(interface {
		DispatchRun(context.Context, apigen.RunDispatch) (apigen.DesignActionResult, error)
	})
	if !ok {
		return nil, errors.New("run dispatch unavailable")
	}
	state, err := source.DispatchRun(ctx, apigen.RunDispatch(*req.Body))
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.DispatchRun400JSONResponse(actionProblem("dispatch_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.DispatchRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.DispatchRun201JSONResponse(state), err
}

func (a *api) ResumeRun(ctx context.Context, req apigen.ResumeRunRequestObject) (apigen.ResumeRunResponseObject, error) {
	source, ok := a.source.(interface {
		ResumeRun(context.Context, string) (apigen.DesignActionResult, error)
	})
	if !ok {
		return nil, errors.New("run dispatch unavailable")
	}
	state, err := source.ResumeRun(ctx, req.RunId)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.ResumeRun400JSONResponse(actionProblem("dispatch_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.ResumeRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.ResumeRun200JSONResponse(state), err
}
