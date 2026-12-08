package livestate

import (
	"context"
	"encoding/json"
	"slices"
	"sort"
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

// listPendingGates finds, for the listed open feature runs, the gate that
// waits for the operator to retry or skip it. It reads the same facts as the
// run detail: an open exec check (gc.kind=ralph) whose latest attempt closed
// without failing, found by addPendingGateControls in its workflow's steps.
// One read lists the open exec checks of the rig; only their workflows are
// read further, so a list with no stopped gate costs that one read.
func (c *Client) listPendingGates(ctx context.Context, rows []featureConvoy, byID map[string]apigen.Run) (map[string]*apigen.RunGate, error) {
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
	gates := map[string]map[string]apigen.RunGate{}
	reads, readCtx := errgroup.WithContext(ctx)
	reads.SetLimit(readParallelism)
	for root, owner := range roots {
		reads.Go(func() error {
			steps, err := c.runBeads(readCtx, "--metadata-field", "gc.root_bead_id="+root)
			if err != nil {
				return err
			}
			mu.Lock()
			defer mu.Unlock()
			if gates[owner.run] == nil {
				gates[owner.run] = map[string]apigen.RunGate{}
			}
			addPendingGateControls(root, owner.unit, steps, gates[owner.run])
			return nil
		})
	}
	if err := reads.Wait(); err != nil {
		return nil, err
	}
	pending := map[string]*apigen.RunGate{}
	for run, found := range gates {
		if gate := firstPendingGate(orderGates(found)); gate != nil {
			pending[run] = gate
		}
	}
	return pending, nil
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
