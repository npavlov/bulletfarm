package livestate

import (
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"

	"golang.org/x/sync/errgroup"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// workflowKeys are the run bead's records of its workflows, the roots the run
// detail reads gate steps from.
var workflowKeys = []string{"bf.plan_workflow", "bf.review_workflow", "bf.build_workflow", "bf.qa_workflow", "bf.workflow_id", "bf.lane_workflow_id"}

// gateOwner is the run, and the unit when the workflow is a unit's, that a
// workflow root belongs to.
type gateOwner struct{ run, unit string }

// listOpenGates finds, for the listed open feature runs, the gates that check
// a finished attempt or wait for the operator to retry or skip them. It reads
// the same facts as the run detail (openGates, placeOpenGates). One read lists
// the open exec checks of the rig; only their workflows are read further, and
// the recorded verdicts only when an attempt waits for its gate.
func (c *Client) listOpenGates(ctx context.Context, rows []featureConvoy, byID map[string]apigen.Run) (map[string][]apigen.RunGate, error) {
	owners := map[string]gateOwner{} // workflow root -> run
	candidates := map[string]bool{}
	for _, row := range rows {
		run, ok := byID[row.ID]
		if !ok || run.Kind != "feature" || run.Status == "closed" || row.Status == "closed" || row.Meta["bf.abort_requested"] == "true" {
			continue
		}
		for _, key := range workflowKeys {
			if root := row.Meta[key]; root != "" {
				owners[root] = gateOwner{run: row.ID}
				candidates[row.ID] = true
			}
		}
	}
	if len(candidates) == 0 {
		return nil, nil
	}
	args := append(c.rigArgs(), "bd", "list", "--include-ephemeral", "--status", "open,in_progress,blocked",
		"--metadata-field", "gc.kind=ralph", "--metadata-field", "gc.check_mode=exec", "--limit", "0", "--json")
	out, err := c.run(ctx, "gc bd list", args...)
	if err != nil {
		return nil, err
	}
	checks, err := decodeRows[runBead](out)
	if err != nil {
		return nil, asUpstream("gc bd list", err)
	}
	roots := map[string]gateOwner{}
	var unknown []string
	for _, check := range checks {
		root := check.Meta["gc.root_bead_id"]
		if root == "" || check.Status == "closed" {
			continue
		}
		if owner, ok := owners[root]; ok {
			roots[root] = owner
		} else if run := check.Meta["bf.run_id"]; candidates[run] {
			roots[root] = gateOwner{run: run, unit: check.Meta["bf.unit_id"]}
		} else {
			unknown = append(unknown, root)
		}
	}
	// A unit's workflow is nested: its root names the unit assignment it
	// drains (gc.drain_member_id), and the assignment names the run.
	if len(unknown) > 0 {
		sort.Strings(unknown)
		workflows, err := c.showBeads(ctx, slices.Compact(unknown))
		if err != nil {
			return nil, err
		}
		member := map[string]string{} // unit assignment -> workflow root
		var members []string
		for _, workflow := range workflows {
			if id := workflow.Meta["gc.drain_member_id"]; id != "" && workflow.Meta["gc.kind"] == "workflow" {
				member[id] = workflow.ID
				members = append(members, id)
			}
		}
		if len(members) > 0 {
			sort.Strings(members)
			units, err := c.showBeads(ctx, slices.Compact(members))
			if err != nil {
				return nil, err
			}
			for _, unit := range units {
				if run := unit.Meta["bf.run_id"]; candidates[run] && member[unit.ID] != "" {
					roots[member[unit.ID]] = gateOwner{run: run, unit: unit.Meta["bf.unit_id"]}
				}
			}
		}
	}
	if len(roots) == 0 {
		return nil, nil
	}
	var mu sync.Mutex
	found := map[string][]openGate{}
	var open []openGate
	reads, readCtx := errgroup.WithContext(ctx)
	reads.SetLimit(readParallelism)
	for root, owner := range roots {
		reads.Go(func() error {
			steps, err := c.runBeads(readCtx, "--metadata-field", "gc.root_bead_id="+root)
			if err != nil {
				return err
			}
			gates := openGates(root, owner.unit, steps)
			mu.Lock()
			defer mu.Unlock()
			found[owner.run] = append(found[owner.run], gates...)
			open = append(open, gates...)
			return nil
		})
	}
	if err := reads.Wait(); err != nil {
		return nil, err
	}
	verdicts, err := c.readGateVerdicts(ctx, open)
	if err != nil {
		return nil, err
	}
	ordered := map[string][]apigen.RunGate{}
	for run, gates := range found {
		placed := map[string]apigen.RunGate{}
		placeOpenGates(gates, verdicts, true, placed)
		ordered[run] = orderGates(placed)
	}
	return ordered, nil
}

// showBeads reads the given beads in one call.
func (c *Client) showBeads(ctx context.Context, ids []string) ([]runBead, error) {
	args := append(c.rigArgs(), "bd", "show", "--json")
	for _, id := range ids {
		args = append(args, "--id="+id)
	}
	out, err := c.run(ctx, "gc bd show", args...)
	if err != nil {
		return nil, err
	}
	var rows []runBead
	if err := json.Unmarshal(out, &rows); err != nil {
		return nil, asUpstream("gc bd show", err)
	}
	return rows, nil
}

// openGate is the latest finished attempt of a step whose exec check has not
// settled: gc is about to run its gate, is running it, or has its verdict and
// has not moved on yet.
type openGate struct {
	key  string
	gate apigen.RunGate
	// last: the step has no attempt left after this one.
	last bool
}

// openGates finds them in one workflow's steps. Gas City's compact exec gates
// keep the attempt number on the agent iteration; its logical step (gc.kind
// ralph) stays open until the verification is settled.
func openGates(root, unit string, steps []runBead) []openGate {
	controls := map[string]runBead{}
	latest := map[string]runBead{}
	attempts := map[string]int{}
	for _, row := range steps {
		m := row.Meta
		if m["gc.kind"] == "ralph" && m["gc.check_mode"] == "exec" && row.Status != "closed" {
			controls[row.ID] = row
		}
		logical := m["gc.logical_bead_id"]
		n, _ := strconv.Atoi(m["gc.attempt"])
		if logical != "" && agentAttempt(row) && n > attempts[logical] {
			latest[logical], attempts[logical] = row, n
		}
	}
	var open []openGate
	for logical, row := range latest {
		m := row.Meta
		control, ok := controls[logical]
		if !ok || row.Status != "closed" || m["bf.gate_skip"] == "true" || m["gc.failure_class"] == "hard" || m["gc.outcome"] == "fail" {
			continue
		}
		n, step := attempts[logical], m["gc.step_id"]
		most, err := strconv.Atoi(control.Meta["gc.max_attempts"])
		open = append(open, openGate{
			key:  fmt.Sprintf("%s/%s/%d", root, step, n),
			gate: apigen.RunGate{Id: row.ID, Step: step, Attempt: n, Unit: unit, Status: "pending", RecordedAt: row.Created},
			last: err == nil && n >= most,
		})
	}
	return open
}

// agentAttempt reports an attempt an agent works on, as opposed to gc's own
// beads around it. gc writes no kind on a step's first attempt and "task" on
// the later ones.
func agentAttempt(row runBead) bool {
	return row.Meta["gc.kind"] == "" || row.Meta["gc.kind"] == "task"
}

// placeOpenGates adds the open gates to a run's gates. One waits for the
// operator (ControlId) only when its recorded verdict refused the step's last
// attempt: before the verdict the gate has still to run or is running, and
// after an earlier attempt Gas City starts the next one by itself. Only a
// feature's gates can be retried or skipped (lib/gate-action.rb).
func placeOpenGates(open []openGate, verdicts map[string]string, decidable bool, gates map[string]apigen.RunGate) {
	for _, o := range open {
		g := gates[o.key]
		if g.Id == "" {
			g = o.gate
		}
		if exit, err := strconv.Atoi(verdicts[o.gate.Id]); err == nil {
			g.Outcome = gateOutcome(exit)
			if exit != 0 && o.last && decidable {
				g.ControlId = o.gate.Id
			}
		}
		gates[o.key] = g
	}
}

// gateOutcome words the exit code of a gate run the pack recorded.
func gateOutcome(exit int) string {
	switch exit {
	case 0:
		return "pass"
	case 75:
		return "error"
	}
	return "fail"
}

// firstUnsettledGate is the first gate, in recorded order, that has no verdict
// yet although its step's work is finished.
func firstUnsettledGate(gates []apigen.RunGate) *apigen.RunGate {
	for i := range gates {
		if gates[i].Status == "pending" && gates[i].Outcome == "" && gates[i].ControlId == "" {
			gate := gates[i]
			return &gate
		}
	}
	return nil
}

// gateVerdicts reads the exit codes of the gate runs the pack recorded
// (lib/gate-output.rb), by the attempt they checked.
func gateVerdicts(rows []runBead) map[string]string {
	verdicts := map[string]string{}
	for _, row := range rows {
		if row.Meta["bf.kind"] == "gate_attempt" && row.Meta["bf.gate_exit"] != "" {
			verdicts[row.Meta["bf.gate_iteration"]] = row.Meta["bf.gate_exit"]
		}
	}
	return verdicts
}

// readGateVerdicts reads the recorded verdicts of the given attempts in one query.
func (c *Client) readGateVerdicts(ctx context.Context, open []openGate) (map[string]string, error) {
	if len(open) == 0 {
		return nil, nil
	}
	ids := make([]string, 0, len(open))
	for _, g := range open {
		ids = append(ids, g.gate.Id+"-gate")
	}
	args := append(c.rigArgs(), "bd", "list", "--all", "--id", strings.Join(ids, ","), "--limit", "0", "--json")
	out, err := c.run(ctx, "gc bd list", args...)
	if err != nil {
		return nil, err
	}
	var rows []runBead
	if err := json.Unmarshal(out, &rows); err != nil {
		return nil, asUpstream("gc bd list", err)
	}
	return gateVerdicts(rows), nil
}
