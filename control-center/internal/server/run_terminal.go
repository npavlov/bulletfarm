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
