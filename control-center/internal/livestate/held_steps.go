package livestate

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"strings"

	"golang.org/x/sync/errgroup"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// heldStep is a step an agent session holds now, with the unit it is for.
//
// A drained unit's step does not name its run: gc cooks one workflow per unit,
// whose root names the unit's record in gc.drain_member_id. Only that record
// carries bf.run_id and bf.unit_id.
type heldStep struct {
	row  runBead
	unit string
}

// isHeld reports a step a session claimed and has not finished.
func isHeld(row runBead) bool {
	return row.Status == "in_progress" && row.Assignee != "" && agentAttempt(row)
}

// sortHeld puts held steps in one order for every reader, once each.
func sortHeld(held []heldStep) []heldStep {
	slices.SortFunc(held, func(a, b heldStep) int {
		return cmp.Or(cmp.Compare(a.unit, b.unit), cmp.Compare(a.row.ID, b.row.ID))
	})
	return slices.CompactFunc(held, func(a, b heldStep) bool { return a.row.ID == b.row.ID })
}

// heldInSteps finds the held steps among workflows already read: steps by
// workflow root, and the unit each root works on.
func heldInSteps(stepsOf map[string][]runBead, units map[string]string) []heldStep {
	var held []heldStep
	for root, steps := range stepsOf {
		for _, row := range steps {
			if isHeld(row) {
				held = append(held, heldStep{row: row, unit: firstNonempty(units[root], row.Meta["bf.unit_id"])})
			}
		}
	}
	return held
}

// heldByRun finds the steps agent sessions hold for the listed runs that are
// at work, by run id: one query for the rig's claimed steps, and one for the
// workflow roots of drained units when there are any. related are the unit
// records already read, by run id. It reads nothing when no run is at work.
func (c *Client) heldByRun(ctx context.Context, runs []apigen.Run, related func() map[string][]runBead) (map[string][]heldStep, error) {
	if !slices.ContainsFunc(runs, awaitsAgent) {
		return nil, nil
	}
	claims, err := c.beadRows(ctx, "--include-ephemeral", "--status", "in_progress", "--has-metadata-key", "gc.session_id")
	if err != nil {
		return nil, err
	}
	claims = slices.DeleteFunc(claims, func(row runBead) bool { return !isHeld(row) })
	owners, err := c.stepOwners(ctx, claims, related)
	if err != nil {
		return nil, err
	}
	held := map[string][]heldStep{}
	for _, row := range claims {
		if owner := owners[row.ID]; owner.run != "" {
			held[owner.run] = append(held[owner.run], heldStep{row: row, unit: owner.unit})
		}
	}
	return held, nil
}

// stepOwner is the run and unit a step works for.
type stepOwner struct{ run, unit string }

// stepOwners names the run and unit of each step. A step of a drained unit is
// resolved through its workflow root, read here in one query, and the unit's
// record in related.
func (c *Client) stepOwners(ctx context.Context, steps []runBead, related func() map[string][]runBead) (map[string]stepOwner, error) {
	owners := make(map[string]stepOwner, len(steps))
	var roots []string
	for _, row := range steps {
		m := row.Meta
		if run := firstNonempty(m["bf.run_id"], m["bf.review_id"]); run != "" {
			owners[row.ID] = stepOwner{run, m["bf.unit_id"]}
		} else if root := m["gc.root_bead_id"]; root != "" {
			roots = append(roots, root)
		}
	}
	if len(roots) == 0 {
		return owners, nil
	}
	slices.Sort(roots)
	rows, err := c.beadRows(ctx, "--all", "--include-ephemeral", "--id", strings.Join(slices.Compact(roots), ","))
	if err != nil {
		return nil, err
	}
	members := map[string]string{}
	for _, row := range rows {
		members[row.ID] = row.Meta["gc.drain_member_id"]
	}
	units := map[string]stepOwner{}
	for run, records := range related() {
		for _, record := range records {
			units[record.ID] = stepOwner{run, record.Meta["bf.unit_id"]}
		}
	}
	for _, row := range steps {
		if _, known := owners[row.ID]; known {
			continue
		}
		if owner, ok := units[members[row.Meta["gc.root_bead_id"]]]; ok {
			owners[row.ID] = owner
		}
	}
	return owners, nil
}

// beadRows lists beads with their metadata, without a limit.
func (c *Client) beadRows(ctx context.Context, filters ...string) ([]runBead, error) {
	args := append(append(c.rigArgs(), "bd", "list"), filters...)
	out, err := c.run(ctx, "gc bd list", append(args, "--brief", "--skip-labels", "--limit", "0", "--json")...)
	if err != nil {
		return nil, err
	}
	rows, err := decodeRows[runBead](out)
	if err != nil {
		return nil, asUpstream("gc bd list", err)
	}
	return rows, nil
}

// listRecords reads what the runs list and the event stream derive stages and
// activity from: every listed run's unit records and the steps agent sessions
// hold, side by side.
func (c *Client) listRecords(ctx context.Context, runs []apigen.Run, rows []featureConvoy) (map[string][]runBead, map[string][]heldStep, error) {
	var related map[string][]runBead
	var held map[string][]heldStep
	read := make(chan struct{})
	reads, readCtx := errgroup.WithContext(ctx)
	reads.Go(func() error {
		defer close(read)
		var err error
		related, err = c.unitRecords(readCtx, rows, "bf.run_id")
		return err
	})
	reads.Go(func() error {
		var err error
		held, err = c.heldByRun(readCtx, runs, func() map[string][]runBead { <-read; return related })
		return err
	})
	err := reads.Wait()
	return related, held, err
}

// awaitsAgent reports a run whose next action a held step can explain.
func awaitsAgent(run apigen.Run) bool {
	return run.Status != "closed" && run.Kind != "legacy" && run.NextAction.State == "active"
}

// agentRole is the role in gc's agent name: "security" in
// "storefront/bulletfarm.security".
func agentRole(meta beadFields) string {
	target := meta["gc.run_target"]
	return firstNonempty(target[strings.LastIndexAny(target, "./")+1:], meta["bf.role"])
}

// roleWord names a role in a sentence: "Security", "Design reviewer".
func roleWord(role string) string {
	switch {
	case role == "":
		return "An agent"
	case role == "manual-qa":
		return "Manual QA"
	case role == "qa-planner":
		return "QA planner"
	case role == "implementer":
		return "Hand"
	case role == "review-triage":
		return "Review triage"
	case role == "review-final":
		return "Final reviewer"
	case strings.HasPrefix(role, "reviewer-security"):
		return "Security reviewer"
	case strings.HasPrefix(role, "reviewer"):
		return "Reviewer"
	}
	return strings.ToUpper(role[:1]) + strings.ReplaceAll(role[1:], "-", " ")
}

// sentence says who works on what: "Security is writing checkout-recovery".
func (h heldStep) sentence() string {
	role, step := agentRole(h.row.Meta), h.step()
	who := roleWord(role)
	switch {
	case role == "qa-planner":
		return who + " is planning the scenarios"
	case step == "exercise":
		return who + " is exercising the feature"
	case step == "clarify":
		return who + " is checking the spec for questions"
	case step == "plan":
		return who + " is writing the design"
	case role == "design-reviewer":
		return who + " is checking the design"
	case step == "solo":
		return who + " is implementing the spec"
	case step == "implement":
		return who + " is writing " + firstNonempty(h.unit, "a unit")
	case step == "test":
		return who + " is testing " + firstNonempty(h.unit, "the feature")
	case step == "integrate":
		return who + " is merging the units"
	case step == "resolve":
		return who + " is merging the target branch"
	case step == "triage":
		return who + " is choosing the reviewers"
	case role == "review-final":
		return who + " is checking the findings"
	case h.row.Meta["bf.review_phase"] == "lane":
		return who + " is checking " + strings.ReplaceAll(step, "-", " and ")
	}
	return who + " is working on " + firstNonempty(h.unit, step, "the step")
}

func (h heldStep) step() string {
	m := h.row.Meta
	return firstNonempty(m["gc.step_id"], m["bf.review_phase"], m["bf.role"], h.row.Title)
}

// heldSentences is how many agents a run's one line names before it counts.
const heldSentences = 3

// describeHeld fills the next action with who works on what now.
func describeHeld(next *apigen.RunNextAction, held []heldStep) {
	var work, who []string
	for _, h := range held {
		work = append(work, h.sentence())
		who = append(who, fmt.Sprintf("%s, session %s", roleWord(agentRole(h.row.Meta)), h.row.Assignee))
	}
	work = slices.Compact(work)
	if more := len(work) - heldSentences; more > 0 {
		work = append(work[:heldSentences], fmt.Sprintf("%d more at work", more))
	}
	next.CurrentStep = humanPhase(held[0].step())
	next.Holder = held[0].row.Assignee
	next.WaitingFor = strings.Join(work, "; ")
	next.AdvanceBy = strings.Join(who, "; ") + "; Gas City confirms the transition"
}

// unitWaits lists the units held back by another one, as "ui waits for api",
// and the units they wait for.
func unitWaits(related []runBead) (waiting, needed []string) {
	units := map[string]runBead{}
	for _, row := range related {
		if id := row.Meta["bf.unit_id"]; id != "" {
			units[id] = row
		}
	}
	add := func(unit, need string) {
		waiting = append(waiting, unit+" waits for "+need)
		needed = append(needed, need)
	}
	for _, row := range related {
		if row.Status == "closed" {
			continue
		}
		if blocked := row.Meta["bf.blocked_by"]; blocked != "" {
			add(row.Meta["bf.unit_id"], blocked)
			continue
		}
		var needs []string
		if raw := row.Meta["bf.unit_needs"]; raw == "" || json.Unmarshal([]byte(raw), &needs) != nil {
			continue
		}
		for _, need := range needs {
			if unit, ok := units[need]; ok && unit.Status != "closed" && unit.Meta["bf.phase"] != "passed" {
				add(row.Meta["bf.unit_id"], need)
			}
		}
	}
	slices.Sort(waiting)
	slices.Sort(needed)
	return slices.Compact(waiting), slices.Compact(needed)
}
