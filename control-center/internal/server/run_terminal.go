package server

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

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

type terminalPreparer interface {
	PrepareTerminal(ctx context.Context, runID, open string) (livestate.TerminalTarget, error)
}

// terminalFailure turns a refusal the operator can act on into its code.
func terminalFailure(err error) (apigen.Error, bool) {
	var refused *livestate.TerminalError
	switch {
	case errors.As(err, &refused):
		return apigen.Error{Error: refused.Code, Message: refused.Message}, true
	case errors.Is(err, livestate.ErrNotFound):
		return apigen.Error{Error: "no_worktree", Message: "The run has no assigned worktree."}, true
	case errors.Is(err, errTooManyTerminalGrants):
		return apigen.Error{Error: "terminal_unavailable", Message: err.Error()}, true
	}
	return apigen.Error{}, false
}

func (a *api) CreateRunTerminalSession(ctx context.Context, req apigen.CreateRunTerminalSessionRequestObject) (apigen.CreateRunTerminalSessionResponseObject, error) {
	if !localIdentity(ctx) {
		return apigen.CreateRunTerminalSession403JSONResponse{Error: "local_terminal_only", Message: "Open the terminal from the panel on the host machine."}, nil
	}
	source, ok := a.source.(terminalPreparer)
	if !ok {
		return apigen.CreateRunTerminalSession409JSONResponse{Error: "terminal_unavailable", Message: "The terminal service is unavailable."}, nil
	}
	target, err := source.PrepareTerminal(ctx, req.RunId, "")
	var token string
	var expires time.Time
	if err == nil {
		token, expires, err = a.terminals.issue(target)
	}
	if body, ok := terminalFailure(err); ok {
		return apigen.CreateRunTerminalSession409JSONResponse(body), nil
	}
	if body, ok := upstream(err); ok {
		return apigen.CreateRunTerminalSession502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(body)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.CreateRunTerminalSession200JSONResponse{
		RunId: target.Run, Session: target.Session, Worktree: target.Worktree,
		AttachedClients: target.Attached, AttachCommand: attachCommand(target),
		Token: token, ExpiresAt: expires.UTC(),
	}, nil
}

func (a *api) LaunchRunTerminal(ctx context.Context, req apigen.LaunchRunTerminalRequestObject) (apigen.LaunchRunTerminalResponseObject, error) {
	if !localIdentity(ctx) {
		return apigen.LaunchRunTerminal403JSONResponse{Error: "local_terminal_only", Message: "Open the terminal from the panel on the host machine."}, nil
	}
	if req.Body == nil || !req.Body.Open.Valid() {
		return apigen.LaunchRunTerminal409JSONResponse{Error: "bad_request", Message: "Choose shell, claude, codex or ide."}, nil
	}
	source, ok := a.source.(terminalPreparer)
	if !ok {
		return apigen.LaunchRunTerminal409JSONResponse{Error: "terminal_unavailable", Message: "The terminal service is unavailable."}, nil
	}
	target, err := source.PrepareTerminal(ctx, req.RunId, string(req.Body.Open))
	if body, ok := terminalFailure(err); ok {
		return apigen.LaunchRunTerminal409JSONResponse(body), nil
	}
	if body, ok := upstream(err); ok {
		return apigen.LaunchRunTerminal502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(body)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.LaunchRunTerminal200JSONResponse{
		Open: apigen.RunTerminalLaunchedOpen(target.Opened), Worktree: target.Worktree,
		Session: target.Session, Program: target.Program,
	}, nil
}

// attachCommand is what a host shell runs to join the same session. The
// socket is named only when it is not the user's default tmux socket.
func attachCommand(t livestate.TerminalTarget) string {
	command := "tmux attach -t =" + t.Session
	if t.Socket == "" {
		return command
	}
	dir := os.Getenv("TMUX_TMPDIR")
	if dir == "" {
		dir = "/tmp"
	}
	if resolved, err := filepath.EvalSymlinks(dir); err == nil {
		dir = resolved
	}
	if t.Socket == filepath.Join(dir, fmt.Sprintf("tmux-%d", os.Getuid()), "default") {
		return command
	}
	return "tmux -S '" + strings.ReplaceAll(t.Socket, "'", `'\''`) + "' attach -t =" + t.Session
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
