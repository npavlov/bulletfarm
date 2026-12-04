package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func (a *api) environment(ctx context.Context, action, id, scope string) (apigen.RunEnvironment, error) {
	source, ok := a.source.(interface {
		RunEnvironment(context.Context, string, string, string) (apigen.RunEnvironment, error)
	})
	if !ok {
		return apigen.RunEnvironment{}, errors.New("preview service unavailable")
	}
	return source.RunEnvironment(ctx, action, id, scope)
}

func (a *api) GetRunEnvironment(ctx context.Context, req apigen.GetRunEnvironmentRequestObject) (apigen.GetRunEnvironmentResponseObject, error) {
	state, err := a.environment(ctx, "status", req.RunId, req.Params.Scope)
	if up, ok := upstream(err); ok {
		return apigen.GetRunEnvironment502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.GetRunEnvironment200JSONResponse(state), err
}

func (a *api) StartRunEnvironment(ctx context.Context, req apigen.StartRunEnvironmentRequestObject) (apigen.StartRunEnvironmentResponseObject, error) {
	state, err := a.environment(ctx, "start", req.RunId, req.Params.Scope)
	if up, ok := upstream(err); ok {
		return apigen.StartRunEnvironment502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.StartRunEnvironment200JSONResponse(state), err
}

func (a *api) StopRunEnvironment(ctx context.Context, req apigen.StopRunEnvironmentRequestObject) (apigen.StopRunEnvironmentResponseObject, error) {
	state, err := a.environment(ctx, "stop", req.RunId, req.Params.Scope)
	if up, ok := upstream(err); ok {
		return apigen.StopRunEnvironment502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.StopRunEnvironment200JSONResponse(state), err
}
