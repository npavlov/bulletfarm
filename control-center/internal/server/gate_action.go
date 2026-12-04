package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func (a *api) gateAction(ctx context.Context, run, gate, action, reason string) (apigen.GateActionResult, error) {
	source, ok := a.source.(interface {
		GateAction(context.Context, string, string, string, string, string) (apigen.GateActionResult, error)
	})
	identity, authorized := auth.FromContext(ctx)
	if !ok || !authorized || identity.Principal == "" {
		return apigen.GateActionResult{}, errors.New("gate action service or operator identity unavailable")
	}
	return source.GateAction(ctx, run, gate, action, identity.Principal, reason)
}

func (a *api) RetryGate(ctx context.Context, req apigen.RetryGateRequestObject) (apigen.RetryGateResponseObject, error) {
	out, err := a.gateAction(ctx, req.RunId, req.GateId, "retry", "")
	if errors.Is(err, livestate.ErrGateAction) {
		return apigen.RetryGate409JSONResponse{Error: "invalid_gate_action", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.RetryGate502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.RetryGate200JSONResponse(out), err
}

func (a *api) SkipGate(ctx context.Context, req apigen.SkipGateRequestObject) (apigen.SkipGateResponseObject, error) {
	if req.Body == nil {
		return apigen.SkipGate409JSONResponse{Error: "invalid_gate_action", Message: "Supply a reason for skipping this gate."}, nil
	}
	out, err := a.gateAction(ctx, req.RunId, req.GateId, "skip", req.Body.Reason)
	if errors.Is(err, livestate.ErrGateAction) {
		return apigen.SkipGate409JSONResponse{Error: "invalid_gate_action", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.SkipGate502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.SkipGate200JSONResponse(out), err
}
