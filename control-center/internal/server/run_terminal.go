package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// Local identity is also checked here so alternate transports can never
// open a host terminal through an in-process API request.
func (a *api) OpenRunTerminal(ctx context.Context, req apigen.OpenRunTerminalRequestObject) (apigen.OpenRunTerminalResponseObject, error) {
	id, ok := auth.FromContext(ctx)
	if !ok || id.Kind != "local" {
		return apigen.OpenRunTerminal403JSONResponse{Error: "local_terminal_only", Message: "Open the terminal from the host machine."}, nil
	}
	source, ok := a.source.(interface {
		OpenTerminal(context.Context, string) error
	})
	if !ok {
		return apigen.OpenRunTerminal409JSONResponse{Error: "unavailable", Message: "The terminal service is unavailable."}, nil
	}
	err := source.OpenTerminal(ctx, req.RunId)
	if errors.Is(err, livestate.ErrTerminalUnavailable) || errors.Is(err, livestate.ErrNotFound) {
		return apigen.OpenRunTerminal409JSONResponse{Error: "terminal_unavailable", Message: err.Error()}, nil
	}
	return apigen.OpenRunTerminal204Response{}, err
}

func (a *api) OpenAgentTerminal(ctx context.Context, req apigen.OpenAgentTerminalRequestObject) (apigen.OpenAgentTerminalResponseObject, error) {
	id, ok := auth.FromContext(ctx)
	if !ok || id.Kind != "local" {
		return apigen.OpenAgentTerminal403JSONResponse{Error: "local_terminal_only", Message: "View the agent terminal from the host machine."}, nil
	}
	source, ok := a.source.(interface {
		OpenAgentTerminal(context.Context, string) error
	})
	if !ok {
		return apigen.OpenAgentTerminal409JSONResponse{Error: "unavailable", Message: "The terminal service is unavailable."}, nil
	}
	err := source.OpenAgentTerminal(ctx, req.AgentId)
	switch {
	case errors.Is(err, livestate.ErrTerminalUnavailable):
		return apigen.OpenAgentTerminal409JSONResponse{Error: "terminal_unavailable", Message: err.Error()}, nil
	case errors.Is(err, livestate.ErrNotFound):
		return apigen.OpenAgentTerminal404JSONResponse{Error: "not_found", Message: "No such agent session on this rig."}, nil
	}
	if body, ok := upstream(err); ok {
		return apigen.OpenAgentTerminal502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(body)}, nil
	}
	return apigen.OpenAgentTerminal204Response{}, err
}
