package livestate

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"slices"
	"strings"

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

// heldByRun finds the steps agent sessions hold among the runs' records, by
// run id. A step of a drained unit is resolved through its workflow root and
// the unit's record.
func heldByRun(records []runBead) map[string][]heldStep {
	byID := make(map[string]runBead, len(records))
	for _, row := range records {
		byID[row.ID] = row
	}
	held := map[string][]heldStep{}
	for _, row := range records {
		if !isHeld(row) {
			continue
		}
		m := row.Meta
		if firstNonempty(m["bf.run_id"], m["bf.review_id"]) == "" {
			m = byID[byID[m["gc.root_bead_id"]].Meta["gc.drain_member_id"]].Meta
		}
		if run := firstNonempty(m["bf.run_id"], m["bf.review_id"]); run != "" {
			held[run] = append(held[run], heldStep{row: row, unit: m["bf.unit_id"]})
		}
	}
	return held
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
