package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) AbortRun(ctx context.Context, req apigen.AbortRunRequestObject) (apigen.AbortRunResponseObject, error) {
	s, ok := a.source.(interface {
		AbortRun(context.Context, string) (apigen.AbortResult, error)
	})
	if !ok {
		return nil, errors.New("abort service unavailable")
	}
	out, err := s.AbortRun(ctx, req.RunId)
	if errors.Is(err, livestate.ErrAbortUnavailable) {
		return apigen.AbortRun409JSONResponse{Error: "abort_unavailable", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.AbortRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.AbortRun200JSONResponse(out), err
}
