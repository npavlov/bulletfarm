package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type reviewFeedbackSource interface {
	ListReviewFeedback(context.Context, string) (apigen.ReviewFeedback, error)
	ApplyReviewFeedback(context.Context, string, apigen.ReviewFeedbackSelection) (apigen.DesignActionResult, error)
}

func (a *api) ListReviewFeedback(ctx context.Context, req apigen.ListReviewFeedbackRequestObject) (apigen.ListReviewFeedbackResponseObject, error) {
	source, ok := a.source.(reviewFeedbackSource)
	if !ok {
		return nil, errors.New("review feedback service unavailable")
	}
	result, err := source.ListReviewFeedback(ctx, req.RunId)
	if errors.Is(err, livestate.ErrReviewFeedback) {
		return apigen.ListReviewFeedback409JSONResponse(actionProblem("feedback_unavailable", err)), nil
	}
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.ListReviewFeedback404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ListReviewFeedback502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ListReviewFeedback200JSONResponse(result), err
}

func (a *api) ApplyReviewFeedback(ctx context.Context, req apigen.ApplyReviewFeedbackRequestObject) (apigen.ApplyReviewFeedbackResponseObject, error) {
	if req.Body == nil {
		return apigen.ApplyReviewFeedback409JSONResponse{Error: "invalid_feedback", Message: "Select at least one comment or finding."}, nil
	}
	source, ok := a.source.(reviewFeedbackSource)
	if !ok {
		return nil, errors.New("review feedback service unavailable")
	}
	result, err := source.ApplyReviewFeedback(ctx, req.RunId, *req.Body)
	if errors.Is(err, livestate.ErrReviewFeedback) {
		return apigen.ApplyReviewFeedback409JSONResponse(actionProblem("invalid_feedback", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ApplyReviewFeedback502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ApplyReviewFeedback200JSONResponse(result), err
}
