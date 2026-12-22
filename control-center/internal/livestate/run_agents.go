package livestate

import (
	"cmp"
	"context"
	"slices"
	"strconv"
	"strings"
	"time"

	"golang.org/x/sync/errgroup"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// RunAttemptReader reads the claimed steps the usage import recorded for a
// run. They outlive gc's own records of them (store.Store).
type RunAttemptReader interface {
	RunAttempts(ctx context.Context, run string) ([]store.UsageAttempt, error)
}

// RunAgents lists the agents that work or worked for one run of any kind, one
// row for each step attempt an agent claimed: those at work first, then the
// finished ones, newest first. It says what the run waits for when none is at
// work. It returns ErrNotFound for an unknown run.
func (c *Client) RunAgents(ctx context.Context, id string) (apigen.RunAgentList, error) {
	list := apigen.RunAgentList{RunId: id, Agents: []apigen.RunAgent{}}
	if !runName.MatchString(id) {
		return list, ErrNotFound
	}
	root, err := c.showRun(ctx, id)
	if err != nil {
		return list, err
	}
	var since []string
	if created, err := time.Parse(time.RFC3339, root.Created); err == nil {
		since = []string{"--created-after", created.Add(-unitWindow).UTC().Format(time.RFC3339)}
	}
	var claims, drains, related []runBead
	reads, readCtx := errgroup.WithContext(ctx)
	reads.Go(func() (err error) {
		filters := append([]string{"--all", "--include-ephemeral", "--has-metadata-key", "gc.session_id"}, since...)
		claims, err = c.beadRows(readCtx, filters...)
		return err
	})
	reads.Go(func() (err error) {
		filters := append([]string{"--all", "--include-ephemeral", "--has-metadata-key", "gc.drain_member_id"}, since...)
		drains, err = c.beadRows(readCtx, filters...)
		return err
	})
	reads.Go(func() (err error) {
		related, err = c.beadRows(readCtx, "--all", "--include-ephemeral", "--metadata-field", "bf.run_id="+id)
		return err
	})
	if err := reads.Wait(); err != nil {
		return list, err
	}

	// A drained unit's step names neither the run nor the unit (heldStep).
	unitOf, unitOfRoot := map[string]string{}, map[string]string{}
	for _, row := range related {
		if unit := row.Meta["bf.unit_id"]; unit != "" {
			unitOf[row.ID] = unit
		}
	}
	for _, row := range drains {
		if unit := unitOf[row.Meta["gc.drain_member_id"]]; unit != "" {
			unitOfRoot[row.ID] = unit
		}
	}
	verdicts := gateVerdicts(related)
	seen := map[string]bool{}
	for _, row := range claims {
		m := row.Meta
		unit := m["bf.unit_id"]
		if owner := firstNonempty(m["bf.run_id"], m["bf.review_id"]); owner == "" {
			unit = unitOfRoot[m["gc.root_bead_id"]]
			if unit == "" {
				continue
			}
		} else if owner != id {
			continue
		}
		if m["gc.step_id"] == "" || !agentAttempt(row) || seen[row.ID] {
			continue
		}
		seen[row.ID] = true
		list.Agents = append(list.Agents, runAgent(row, unit, verdicts[row.ID]))
	}
	if c.Attempts != nil {
		recorded, err := c.Attempts.RunAttempts(ctx, id)
		if err != nil {
			return list, err
		}
		for _, a := range recorded {
			if !seen[a.ID] {
				list.Agents = append(list.Agents, recordedAgent(a))
			}
		}
	}
	slices.SortStableFunc(list.Agents, func(a, b apigen.RunAgent) int {
		if a.Running != b.Running {
			if a.Running {
				return -1
			}
			return 1
		}
		return cmp.Or(startOf(b).Compare(startOf(a)), cmp.Compare(a.Id, b.Id))
	})
	if err := c.runAgentSessions(ctx, list.Agents); err != nil {
		return list, err
	}
	if len(list.Agents) == 0 || !list.Agents[0].Running {
		list.WaitingFor, err = c.runWaitsFor(ctx, root)
	}
	return list, err
}

func startOf(a apigen.RunAgent) time.Time {
	if a.StartedAt == nil {
		return time.Time{}
	}
	return *a.StartedAt
}

// runAgent is one claimed step attempt. verdict is the exit code of the gate
// that checked it, empty when none is recorded.
func runAgent(row runBead, unit, verdict string) apigen.RunAgent {
	m := row.Meta
	attempt, _ := strconv.Atoi(m["gc.attempt"])
	agent := apigen.RunAgent{Id: row.ID, SessionId: m["gc.session_id"], Role: agentRole(m), UnitId: unit, Step: m["gc.step_id"],
		Attempt: attempt, Running: isHeld(row), StartedAt: agentTime(firstNonempty(m["gc.claimed_at"], row.Created))}
	if agent.Running {
		return agent
	}
	agent.FinishedAt = agentTime(row.Closed)
	agent.LastActiveAt = agent.FinishedAt
	agent.Result = m["gc.outcome"]
	if exit, err := strconv.Atoi(verdict); err == nil {
		agent.Result = gateOutcome(exit)
	}
	return agent
}

// recordedAgent is a claimed step gc no longer keeps.
func recordedAgent(a store.UsageAttempt) apigen.RunAgent {
	started := a.ClaimedAt
	agent := apigen.RunAgent{Id: a.ID, SessionId: a.SessionID, Role: a.Role[strings.LastIndexAny(a.Role, "./")+1:], UnitId: a.UnitID, StartedAt: &started}
	if !a.ClosedAt.IsZero() {
		finished := a.ClosedAt
		agent.FinishedAt, agent.LastActiveAt = &finished, &finished
	}
	return agent
}

// runAgentSessions fills what the sessions say: the model and effort of each,
// and the state and last activity of those at work.
func (c *Client) runAgentSessions(ctx context.Context, agents []apigen.RunAgent) error {
	if len(agents) == 0 {
		return nil
	}
	sessions := make([]apigen.AgentSession, 0, len(agents))
	for _, a := range agents {
		sessions = append(sessions, apigen.AgentSession{Id: a.SessionId})
	}
	live := map[string]apigen.AgentSession{}
	if agents[0].Running {
		rig, err := c.agentRig(ctx)
		if err != nil {
			return err
		}
		open, err := c.agentSessions(ctx, rig, "open", "")
		if err != nil {
			return err
		}
		for _, s := range open {
			live[s.Id] = s
		}
	}
	if err := c.agentSettings(ctx, sessions, nil); err != nil {
		return err
	}
	for i := range agents {
		a, s := &agents[i], sessions[i]
		a.Model, a.ModelSource, a.Effort, a.EffortSource = s.Model, s.ModelSource, s.Effort, s.EffortSource
		if session, ok := live[a.SessionId]; ok && a.Running {
			a.State, a.LastActiveAt = session.State, session.LastActiveAt
		}
	}
	return nil
}

// runWaitsFor says what a run with no agent at work waits for, as the run's
// own next action does.
func (c *Client) runWaitsFor(ctx context.Context, root featureConvoy) (string, error) {
	if root.Status == "closed" {
		run := root.summary(nil)
		applyRunType(&run, root)
		return run.NextAction.WaitingFor, nil
	}
	detail, err := c.GetRunProgress(ctx, root.ID)
	return detail.NextAction.WaitingFor, err
}
