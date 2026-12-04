package server

import (
	"context"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type agentTerminalSource struct {
	livestate.Source
	id  string
	err error
}

func (s *agentTerminalSource) OpenAgentTerminal(_ context.Context, id string) error {
	s.id = id
	return s.err
}

func TestAgentTerminalUsesOnlyLocalIdentityAndSelectedSession(t *testing.T) {
	s := &agentTerminalSource{}
	api := &api{source: s}
	request := apigen.OpenAgentTerminalRequestObject{AgentId: "demo-agent"}
	ctx := context.Background()
	for _, ctx := range []context.Context{ctx, auth.WithIdentity(ctx, auth.Identity{Kind: "device", Subject: "paired"})} {
		response, err := api.OpenAgentTerminal(ctx, request)
		if _, ok := response.(apigen.OpenAgentTerminal403JSONResponse); !ok || err != nil || s.id != "" {
			t.Fatalf("nonlocal terminal: %T, %v, source received %q", response, err, s.id)
		}
	}
	local := auth.WithIdentity(ctx, auth.Identity{Kind: "local"})
	response, err := api.OpenAgentTerminal(local, request)
	if _, ok := response.(apigen.OpenAgentTerminal204Response); !ok || err != nil || s.id != request.AgentId {
		t.Fatalf("local terminal: %T, %v, source received %q", response, err, s.id)
	}
	s.err = livestate.ErrTerminalUnavailable
	response, err = api.OpenAgentTerminal(local, request)
	if _, ok := response.(apigen.OpenAgentTerminal409JSONResponse); !ok || err != nil {
		t.Fatalf("unavailable terminal: %T, %v", response, err)
	}
	s.err = livestate.ErrNotFound
	response, err = api.OpenAgentTerminal(local, request)
	if _, ok := response.(apigen.OpenAgentTerminal404JSONResponse); !ok || err != nil {
		t.Fatalf("unknown session: %T, %v", response, err)
	}
}
