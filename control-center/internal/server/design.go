package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) designAction(ctx context.Context, action, run, note, expected string, edit *apigen.DesignEdit) (apigen.DesignActionResult, error) {
	source, ok := a.source.(interface {
		RunDesign(context.Context, string, string, string, string, *apigen.DesignEdit) (apigen.DesignActionResult, error)
	})
	if !ok {
		return apigen.DesignActionResult{}, errors.New("design service unavailable")
	}
	return source.RunDesign(ctx, action, run, note, expected, edit)
}

func (a *api) GetRunDesign(ctx context.Context, req apigen.GetRunDesignRequestObject) (apigen.GetRunDesignResponseObject, error) {
	state, err := a.designAction(ctx, "read", req.RunId, "", "", nil)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.GetRunDesign400JSONResponse(actionProblem("design_rejected", err)), nil
	}
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetRunDesign404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.GetRunDesign502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.GetRunDesign200JSONResponse(state), err
}

func (a *api) EditRunDesign(ctx context.Context, req apigen.EditRunDesignRequestObject) (apigen.EditRunDesignResponseObject, error) {
	if req.Body == nil {
		return apigen.EditRunDesign400JSONResponse{Error: "bad_request", Message: "Request body is required."}, nil
	}
	state, err := a.designAction(ctx, "edit", req.RunId, "", "", (*apigen.DesignEdit)(req.Body))
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.EditRunDesign400JSONResponse(actionProblem("design_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.EditRunDesign502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.EditRunDesign200JSONResponse(state), err
}

func (a *api) ApproveRunDesign(ctx context.Context, req apigen.ApproveRunDesignRequestObject) (apigen.ApproveRunDesignResponseObject, error) {
	var expected string
	if req.Params.XDesignSHA256 != nil {
		expected = *req.Params.XDesignSHA256
	}
	state, err := a.designAction(ctx, "approve", req.RunId, "", expected, nil)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.ApproveRunDesign400JSONResponse(actionProblem("design_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.ApproveRunDesign502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.ApproveRunDesign200JSONResponse(state), err
}

func (a *api) SendBackRunDesign(ctx context.Context, req apigen.SendBackRunDesignRequestObject) (apigen.SendBackRunDesignResponseObject, error) {
	if req.Body == nil {
		return apigen.SendBackRunDesign400JSONResponse{Error: "bad_request", Message: "Request body is required."}, nil
	}
	state, err := a.designAction(ctx, "send-back", req.RunId, req.Body.Note, "", nil)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.SendBackRunDesign400JSONResponse(actionProblem("design_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.SendBackRunDesign502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.SendBackRunDesign200JSONResponse(state), err
}
