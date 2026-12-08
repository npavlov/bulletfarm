package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) DispatchReview(ctx context.Context, req apigen.DispatchReviewRequestObject) (apigen.DispatchReviewResponseObject, error) {
	if req.Body == nil {
		return apigen.DispatchReview400JSONResponse{Error: "bad_request", Message: "Supply a change or an order to preview."}, nil
	}
	source, ok := a.source.(interface {
		DispatchReview(context.Context, apigen.ReviewDispatchRequest) (apigen.ReviewDispatchResult, error)
	})
	if !ok {
		return nil, errors.New("review dispatch unavailable")
	}
	result, err := source.DispatchReview(ctx, apigen.ReviewDispatchRequest(*req.Body))
	if errors.Is(err, livestate.ErrReviewTarget) {
		return apigen.DispatchReview400JSONResponse(actionProblem("invalid_review", err)), nil
	}
	if errors.Is(err, livestate.ErrReviewFailed) {
		return apigen.DispatchReview502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(actionProblem("review_failed", err))}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.DispatchReview502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.DispatchReview200JSONResponse(result), err
}
