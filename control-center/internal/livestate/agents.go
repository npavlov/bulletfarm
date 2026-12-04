package livestate

import (
	"cmp"
	"context"
	"errors"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/usage"
)

var ErrAgentInactive = errors.New("session is not active")

type nativeAgent struct {
	ID, Name, Template, Provider, State, Title, Rig, Alias string
	AgentName                                              string `json:"agent_name"`
	SessionName                                            string `json:"session_name"`
	WorkerDir                                              string `json:"worker_dir"`
	WorkDir                                                string `json:"work_dir"`
	CreatedAt                                              string `json:"created_at"`
	LastActive                                             string `json:"last_active"`
	Closed                                                 bool
}

func (a nativeAgent) session(rig string) (apigen.AgentSession, bool) {
	if rig == "" || (a.Rig != "" && a.Rig != rig) || !runName.MatchString(a.ID) {
		return apigen.AgentSession{}, false
	}
	template := a.Template
	if scope, name, scoped := strings.Cut(template, "/"); scoped {
		if scope != rig {
			return apigen.AgentSession{}, false
		}
		template = name
	} else if a.Rig != rig {
		return apigen.AgentSession{}, false
	}
	role, ok := strings.CutPrefix(template, "bulletfarm.")
	if !ok || !runName.MatchString(role) {
		return apigen.AgentSession{}, false
	}
	state := a.State
	if a.Closed {
		state = "closed"
	}
	if state == "" {
		return apigen.AgentSession{}, false
	}
	return apigen.AgentSession{Id: a.ID, Rig: rig, Name: cmp.Or(a.Name, a.Alias, a.AgentName, a.SessionName, a.ID),
		Role: role, Template: a.Template, Provider: a.Provider, Title: a.Title, State: state,
		CreatedAt: agentTime(a.CreatedAt), LastActiveAt: agentTime(a.LastActive), WorkDir: cmp.Or(a.WorkerDir, a.WorkDir), SessionName: a.SessionName}, true
}

func (c *Client) agentRig(ctx context.Context) (string, error) {
	if c.Rig != "" {
		return c.Rig, nil
	}
	var inventory struct {
		Rigs []struct {
			Name string
			HQ   bool
		}
	}
	if err := c.runJSON(ctx, "gc rig list", &inventory, "rig", "list", "--json"); err != nil {
		return "", err
	}
	var rig string
	for _, item := range inventory.Rigs {
		if item.HQ || item.Name == "" {
			continue
		}
		if rig != "" {
			return "", asUpstream("agent directory", errors.New("select a rig to view its sessions"))
		}
		rig = item.Name
	}
	if rig == "" {
		return "", asUpstream("agent directory", errors.New("no configured rig"))
	}
	return rig, nil
}

func (c *Client) agentSessions(ctx context.Context) ([]apigen.AgentSession, error) {
	rig, err := c.agentRig(ctx)
	if err != nil {
		return nil, err
	}
	var list struct{ Sessions []nativeAgent }
	err = c.runJSON(ctx, "gc session list", &list, "--rig", rig, "session", "list", "--state", "all", "--json")
	if err != nil {
		return nil, err
	}
	if list.Sessions == nil {
		return nil, asUpstream("gc session list", errors.New("missing session directory"))
	}
	agents := make([]apigen.AgentSession, 0, len(list.Sessions))
	seen := map[string]bool{}
	for _, row := range list.Sessions {
		if seen[row.ID] {
			return nil, asUpstream("gc session list", errors.New("duplicate session ID"))
		}
		seen[row.ID] = true
		if agent, ok := row.session(rig); ok {
			agents = append(agents, agent)
		}
	}
	sort.Slice(agents, func(i, j int) bool {
		a, b := agents[i], agents[j]
		if (a.State == "active") != (b.State == "active") {
			return a.State == "active"
		}
		if a.Name != b.Name {
			return a.Name < b.Name
		}
		return a.Id < b.Id
	})
	return agents, nil
}

func agentTime(raw string) *time.Time {
	t, err := time.Parse(time.RFC3339Nano, raw)
	if err != nil || t.IsZero() {
		return nil
	}
	return &t
}

func (c *Client) agentClaims(ctx context.Context, agents []apigen.AgentSession) error {
	if !slices.ContainsFunc(agents, func(a apigen.AgentSession) bool { return a.State == "active" }) {
		return nil
	}
	claims, err := usage.CurrentAssignments(ctx, c.Runner, agents[0].Rig)
	if err != nil {
		return asUpstream("gc bd session claims", err)
	}
	for i := range agents {
		if agents[i].State == "active" {
			work := claims[agents[i].Id]
			agents[i].RunId, agents[i].UnitId, agents[i].BeadId = work.Run, work.Unit, work.Bead
		}
	}
	return nil
}

func (c *Client) ListAgents(ctx context.Context) ([]apigen.AgentSession, error) {
	agents, err := c.agentSessions(ctx)
	if err == nil {
		err = c.agentClaims(ctx, agents)
	}
	return agents, err
}

func (c *Client) findAgent(ctx context.Context, id string) (apigen.AgentSession, error) {
	if !runName.MatchString(id) {
		return apigen.AgentSession{}, ErrNotFound
	}
	agents, err := c.agentSessions(ctx)
	if err != nil {
		return apigen.AgentSession{}, err
	}
	for _, agent := range agents {
		if agent.Id == id {
			return agent, nil
		}
	}
	return apigen.AgentSession{}, ErrNotFound
}

func (c *Client) GetAgent(ctx context.Context, id string) (apigen.AgentSession, error) {
	agent, err := c.findAgent(ctx, id)
	if err != nil {
		return agent, err
	}
	one := []apigen.AgentSession{agent}
	err = c.agentClaims(ctx, one)
	return one[0], err
}

func (c *Client) StopAgent(ctx context.Context, id string) (apigen.AgentStopResult, error) {
	var out apigen.AgentStopResult
	agent, err := c.findAgent(ctx, id)
	if err != nil {
		return out, err
	}
	if agent.State != "active" {
		return out, ErrAgentInactive
	}
	var ack struct {
		OK            bool
		Action, State string
		SessionID     string `json:"session_id"`
	}
	err = c.runJSON(ctx, "gc session suspend", &ack, "--rig", agent.Rig, "session", "suspend", id, "--json")
	if err != nil {
		return out, err
	}
	if !ack.OK || ack.Action != "suspend" || ack.SessionID != id || ack.State != "suspended" {
		return out, asUpstream("gc session suspend", errors.New("unexpected suspension acknowledgement"))
	}
	return apigen.AgentStopResult{Id: id, State: ack.State}, nil
}
