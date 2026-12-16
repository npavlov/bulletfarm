package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) StartManualQa(ctx context.Context, req apigen.StartManualQaRequestObject) (apigen.StartManualQaResponseObject, error) {
	source, ok := a.source.(interface {
		StartManualQA(context.Context, string) (apigen.ManualQAReport, error)
	})
	if !ok {
		return nil, errors.New("QA service unavailable")
	}
	out, err := source.StartManualQA(ctx, req.RunId)
	if errors.Is(err, livestate.ErrQAUnavailable) {
		return apigen.StartManualQa409JSONResponse(actionProblem("qa_unavailable", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.StartManualQa502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.StartManualQa200JSONResponse(out), err
}

func (a *api) ListManualQaReports(ctx context.Context, req apigen.ListManualQaReportsRequestObject) (apigen.ListManualQaReportsResponseObject, error) {
	source, ok := a.source.(interface {
		ManualQAHistory(context.Context, string) (apigen.ManualQAHistory, error)
	})
	if !ok {
		return nil, errors.New("QA service unavailable")
	}
	out, err := source.ManualQAHistory(ctx, req.RunId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.ListManualQaReports404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ListManualQaReports502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ListManualQaReports200JSONResponse(out), err
}
