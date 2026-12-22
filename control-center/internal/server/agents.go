package server

import (
	"context"
	"errors"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type agentDirectory interface {
	ListAgents(context.Context, apigen.ListAgentsParamsState) ([]apigen.AgentSession, error)
	GetAgent(context.Context, string) (apigen.AgentSession, error)
	StopAgent(context.Context, string) (apigen.AgentStopResult, error)
}

type runAgentDirectory interface {
	RunAgents(context.Context, string) (apigen.RunAgentList, error)
}

func (a *api) ListRunAgents(ctx context.Context, req apigen.ListRunAgentsRequestObject) (apigen.ListRunAgentsResponseObject, error) {
	s, ok := a.source.(runAgentDirectory)
	if !ok {
		return nil, errors.New("agent directory unavailable")
	}
	list, err := s.RunAgents(ctx, req.RunId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.ListRunAgents404JSONResponse{Error: "not_found", Message: "No such run."}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ListRunAgents502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ListRunAgents200JSONResponse(list), err
}

func (a *api) ListAgents(ctx context.Context, req apigen.ListAgentsRequestObject) (apigen.ListAgentsResponseObject, error) {
	s, ok := a.source.(agentDirectory)
	if !ok {
		return nil, errors.New("agent directory unavailable")
	}
	agents, err := s.ListAgents(ctx, req.Params.State)
	if errors.Is(err, livestate.ErrAgentState) {
		return apigen.ListAgents400JSONResponse{Error: "invalid_state", Message: err.Error()}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.ListAgents502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.ListAgents200JSONResponse{Agents: agents}, err
}

func (a *api) GetAgent(ctx context.Context, req apigen.GetAgentRequestObject) (apigen.GetAgentResponseObject, error) {
	s, ok := a.source.(agentDirectory)
	if !ok {
		return nil, errors.New("agent directory unavailable")
	}
	agent, err := s.GetAgent(ctx, req.AgentId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetAgent404JSONResponse{Error: "not_found", Message: "Agent session not found on this rig."}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.GetAgent502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.GetAgent200JSONResponse(agent), err
}

func (a *api) StopAgent(ctx context.Context, req apigen.StopAgentRequestObject) (apigen.StopAgentResponseObject, error) {
	s, ok := a.source.(agentDirectory)
	if !ok {
		return nil, errors.New("agent directory unavailable")
	}
	result, err := s.StopAgent(ctx, req.AgentId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.StopAgent404JSONResponse{Error: "not_found", Message: "Agent session not found on this rig."}, nil
	}
	if errors.Is(err, livestate.ErrAgentInactive) {
		return apigen.StopAgent409JSONResponse{Error: "agent_inactive", Message: "Only an active agent session can be stopped."}, nil
	}
	if e, ok := upstream(err); ok {
		return apigen.StopAgent502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	return apigen.StopAgent200JSONResponse(result), err
}
