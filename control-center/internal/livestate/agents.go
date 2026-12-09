package livestate

import (
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/usage"
)

var ErrAgentState = errors.New("unsupported agent session state")
var ErrAgentInactive = errors.New("session is not active")

type nativeAgent struct {
	ID, Name, Template, Provider, State, Title, Rig, Alias string
	AgentName                                              string `json:"agent_name"`
	SessionName                                            string `json:"session_name"`
	WorkerDir                                              string `json:"worker_dir"`
	WorkDir                                                string `json:"work_dir"`
	CreatedAt                                              string `json:"created_at"`
	LastActive                                             string `json:"last_active"`
	// Command is the command gc launched the session with (session bead
	// metadata only): the configured model and effort are read from it.
	Command string
	Closed  bool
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

func (c *Client) agentSessions(ctx context.Context, rig, state, template string) ([]apigen.AgentSession, error) {
	args := []string{"--rig", rig, "session", "list", "--state", state}
	if template != "" {
		args = append(args, "--template", template)
	}
	var list struct{ Sessions []nativeAgent }
	err := c.runJSON(ctx, "gc session list", &list, append(args, "--json")...)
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

func (c *Client) agentClaims(ctx context.Context, agents []apigen.AgentSession, id string) error {
	if !slices.ContainsFunc(agents, func(a apigen.AgentSession) bool { return a.State == "active" }) {
		return nil
	}
	claims, err := usage.CurrentAssignments(ctx, c.Runner, agents[0].Rig, id)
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

func (c *Client) ListAgents(ctx context.Context, state apigen.ListAgentsParamsState) ([]apigen.AgentSession, error) {
	if state == "" {
		state = "all"
	}
	if !state.Valid() {
		return nil, ErrAgentState
	}
	rig, err := c.agentRig(ctx)
	if err != nil {
		return nil, err
	}
	nativeState := string(state)
	// Gas City filters persisted rows before it downgrades a stopped active runtime to asleep.
	if state == "asleep" {
		nativeState = "asleep,active"
	}
	agents, err := c.agentSessions(ctx, rig, nativeState, "")
	if err == nil && state != "all" {
		agents = slices.DeleteFunc(agents, func(a apigen.AgentSession) bool { return a.State != string(state) })
	}
	if err == nil {
		err = c.agentClaims(ctx, agents, "")
	}
	if err == nil {
		err = c.agentSettings(ctx, agents, nil)
	}
	return agents, err
}

// Resolve the exact city session bead first. An explicit --rig would query
// the rig's work ledger instead of the city's (possibly relocated) session store.
// It also returns the session bead's metadata.
func (c *Client) findAgent(ctx context.Context, id string) (apigen.AgentSession, nativeAgent, error) {
	var zero apigen.AgentSession
	if !runName.MatchString(id) {
		return zero, nativeAgent{}, ErrNotFound
	}
	rig, err := c.agentRig(ctx)
	if err != nil {
		return zero, nativeAgent{}, err
	}
	raw, err := c.run(ctx, "gc bd show session", "bd", "show", id, "--json")
	if err != nil {
		return zero, nativeAgent{}, notFoundOr(err)
	}
	type sessionBead struct {
		ID, Status, Title string
		Type              string `json:"issue_type"`
		CreatedAt         string `json:"created_at"`
		Labels            []string
		Metadata          nativeAgent
	}
	var rows []sessionBead
	if bytes.HasPrefix(bytes.TrimSpace(raw), []byte("{")) {
		var row sessionBead
		err = json.Unmarshal(raw, &row)
		rows = append(rows, row)
	} else {
		err = json.Unmarshal(raw, &rows)
	}
	if err != nil {
		return zero, nativeAgent{}, asUpstream("gc bd show session", err)
	}
	if len(rows) != 1 || rows[0].ID != id {
		return zero, nativeAgent{}, ErrNotFound
	}
	b := rows[0]
	if b.Type != "session" && !(b.Type == "" && slices.Contains(b.Labels, "gc:session")) {
		return zero, nativeAgent{}, ErrNotFound
	}
	a := b.Metadata
	a.ID, a.CreatedAt, a.Title, a.Closed = b.ID, b.CreatedAt, b.Title, b.Status == "closed"
	// Older unqualified templates derive the rig from the scoped runtime name.
	if a.Rig == "" && !strings.Contains(a.Template, "/") {
		if scope, _, scoped := strings.Cut(a.SessionName, "--"); scoped {
			a.Rig = scope
		}
	}
	state := a.State
	switch state {
	case "awake":
		state = "active"
	case "drained":
		state = "asleep"
	}
	a.State = state
	agent, owned := a.session(rig)
	if owned && (a.Closed || state != "active") {
		return agent, a, nil
	}
	// Older records can lack a rig on their unqualified template. Only the
	// native view can establish ownership then; never use the requested rig as evidence.
	legacyUnscoped := a.Rig == "" && strings.HasPrefix(a.Template, "bulletfarm.") && runName.MatchString(strings.TrimPrefix(a.Template, "bulletfarm."))
	if !owned && !legacyUnscoped {
		return zero, nativeAgent{}, ErrNotFound
	}
	if a.Closed {
		state = "closed"
	}
	if state == "" {
		state = "open"
	}
	// Only the native session view accounts for runtime liveness. It can report
	// asleep even while the last persisted state still says active.
	scoped, err := c.agentSessions(ctx, rig, state, a.Template)
	if err != nil {
		return zero, nativeAgent{}, err
	}
	for _, candidate := range scoped {
		if candidate.Id == id && candidate.Template == a.Template {
			return candidate, a, nil
		}
	}
	return zero, nativeAgent{}, ErrNotFound
}

func (c *Client) GetAgent(ctx context.Context, id string) (apigen.AgentSession, error) {
	agent, bead, err := c.findAgent(ctx, id)
	if err != nil {
		return agent, err
	}
	one := []apigen.AgentSession{agent}
	err = c.agentClaims(ctx, one, id)
	if err == nil {
		err = c.agentSettings(ctx, one, map[string]nativeAgent{id: bead})
	}
	return one[0], err
}

func (c *Client) StopAgent(ctx context.Context, id string) (apigen.AgentStopResult, error) {
	var out apigen.AgentStopResult
	agent, _, err := c.findAgent(ctx, id)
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
