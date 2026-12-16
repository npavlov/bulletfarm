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
	"time"

	"golang.org/x/sync/errgroup"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// bd accepts native numbers and booleans as metadata values as well as
// strings. Only scalar metadata is used in a run summary.
type beadFields map[string]string

func (m *beadFields) UnmarshalJSON(data []byte) error {
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	fields := make(beadFields)
	for k, v := range raw {
		if len(v) == 0 {
			continue
		}
		switch v[0] {
		case '"':
			var s string
			if err := json.Unmarshal(v, &s); err != nil {
				return err
			}
			fields[k] = s
		case '{', '[', 'n':
		default:
			fields[k] = string(v)
		}
	}
	*m = fields
	return nil
}

type runBead struct {
	Created  string     `json:"created_at"`
	Updated  string     `json:"updated_at"`
	Closed   string     `json:"closed_at"`
	ID       string     `json:"id"`
	Title    string     `json:"title"`
	Status   string     `json:"status"`
	Type     string     `json:"issue_type"`
	Assignee string     `json:"assignee"`
	Meta     beadFields `json:"metadata"`
}

func (c *Client) runBeads(ctx context.Context, filters ...string) ([]runBead, error) {
	args := append(c.rigArgs(), "bd", "list", "--all", "--include-ephemeral", "--include-gates", "--limit", "0", "--json")
	out, err := c.run(ctx, "gc bd list", append(args, filters...)...)
	if err != nil {
		return nil, err
	}
	rows, err := decodeRows[runBead](out)
	if err != nil {
		return nil, asUpstream("gc bd list", err)
	}
	return rows, nil
}

// ListFeatures returns pipeline roots. Completed features are included only
// when a caller explicitly needs their recorded published revisions for QA.
func (c *Client) ListFeatures(ctx context.Context, includeCompleted ...bool) ([]apigen.Run, error) {
	completed := len(includeCompleted) > 0 && includeCompleted[0]
	if c.Rig != "" {
		return c.rigFeatures(ctx, completed)
	}
	var city struct {
		Rigs []struct {
			Name string
			HQ   bool
		}
	}
	if err := c.runJSON(ctx, "gc rig list", &city, "rig", "list", "--json"); err != nil {
		return nil, err
	}
	features := []apigen.Run{}
	for _, rig := range city.Rigs {
		if rig.HQ {
			continue
		}
		client := Client{Runner: c.Runner, Rig: rig.Name}
		runs, err := client.rigFeatures(ctx, completed)
		if err != nil {
			return nil, err
		}
		features = append(features, runs...)
	}
	sort.Slice(features, func(i, j int) bool { return features[i].Id < features[j].Id })
	return features, nil
}

// The main convoy owns a separate unit convoy. Native check beads also live
// under their workflow roots, including one nested workflow per drained unit.
func (c *Client) enrichRun(ctx context.Context, detail *apigen.RunDetail, projection runProjection) error {
	id := detail.Run.Id
	rows, err := c.runBeads(ctx, "--id", id)
	if err != nil {
		return err
	}
	var root *runBead
	if len(rows) > 0 && rows[0].ID == id {
		root = &rows[0]
	}
	return c.enrichFromRoot(ctx, detail, projection, root)
}

// prepareDetail sets what the run's root bead says by itself. It reports
// whether that is all there is to read: no root, or a legacy run.
func (c *Client) prepareDetail(detail *apigen.RunDetail, root *runBead) (bool, error) {
	if root == nil {
		applyRunType(&detail.Run, featureConvoy{})
		setRunNextAction(detail, runBead{}, nil, nil)
		return true, nil
	}
	meta := root.Meta
	applyRunType(&detail.Run, featureConvoy{runBead: *root})
	detail.Phase = meta["bf.phase"]
	detail.Flow = meta["bf.flow"]
	detail.Mode = meta["bf.mode"]
	detail.ProposalUrl = meta["bf.pr_url"]
	// Rework moves the implementation base to the published head; the run's
	// base stays the target's commit it was dispatched from, or the one an
	// update merged since (commands/changes/changes.rb reads it the same way).
	detail.BaseCommit = meta["bf.implementation_base"]
	if meta["bf.rework_generation"] != "" && meta["bf.start_commit"] != "" {
		detail.BaseCommit = meta["bf.start_commit"]
	}
	detail.BaseCommit = firstNonempty(meta["bf.update_target"], detail.BaseCommit)
	detail.PublishedHead = meta["bf.published_head"]
	detail.Verification = runVerification(meta["bf.verification"])
	if detail.Run.Kind == "legacy" {
		setRunNextAction(detail, *root, nil, nil)
		return true, nil
	}
	return false, c.setTypeSpecificDetail(detail, *root)
}

// readParallelism bounds the gc processes one request starts at a time.
const readParallelism = 6

// enrichFromRoot reads what the run detail needs beyond its root bead. Reads
// that do not depend on each other run concurrently, a few at a time.
func (c *Client) enrichFromRoot(ctx context.Context, detail *apigen.RunDetail, projection runProjection, rootBead *runBead) error {
	done, err := c.prepareDetail(detail, rootBead)
	if done || err != nil {
		return err
	}
	id, meta := detail.Run.Id, rootBead.Meta
	filters := []string{"--metadata-field", "bf.run_id=" + id}
	if projection == runUnitsOnly {
		if detail.Run.Kind == "feature" {
			filters = append(filters, "--has-metadata-key", "bf.unit_paths", "--brief", "--skip-labels")
		}
		related, err := c.runBeads(ctx, filters...)
		if err != nil {
			return err
		}
		setPlannedUnits(detail, related, meta["bf.rework_generation"])
		setTrackUnits(detail, related)
		return nil
	}

	reads, readCtx := errgroup.WithContext(ctx)
	reads.SetLimit(readParallelism)
	if projection == runWithDesign && meta["bf.flow"] == "full" {
		reads.Go(func() error {
			design, err := c.RunDesign(readCtx, "read", id, "", "", nil)
			if err == nil && design.Content != nil {
				detail.Design = *design.Content
			}
			return err
		})
	}
	var mu sync.Mutex
	stepsOf := map[string][]runBead{}
	readSteps := func(workflow string) {
		mu.Lock()
		_, started := stepsOf[workflow]
		if !started {
			// Marks the read as started; a finished read keeps its rows.
			stepsOf[workflow] = nil
		}
		mu.Unlock()
		if started {
			return
		}
		reads.Go(func() error {
			rows, err := c.runBeads(readCtx, "--metadata-field", "gc.root_bead_id="+workflow)
			mu.Lock()
			stepsOf[workflow] = rows
			mu.Unlock()
			return err
		})
	}
	roots := map[string]string{}
	for _, key := range []string{"bf.plan_workflow", "bf.review_workflow", "bf.build_workflow", "bf.qa_workflow", "bf.workflow_id", "bf.lane_workflow_id"} {
		if root := meta[key]; root != "" {
			roots[root] = ""
			readSteps(root)
		}
	}
	related, err := c.runBeads(readCtx, filters...)
	if err != nil {
		_ = reads.Wait()
		return err
	}
	setPlannedUnits(detail, related, meta["bf.rework_generation"])
	// Each drained unit nests its own workflow; find them together.
	nested := make([][]runBead, len(related))
	drains, drainCtx := errgroup.WithContext(readCtx)
	drains.SetLimit(readParallelism)
	for i, row := range related {
		if row.Meta["bf.unit_paths"] != "" && row.Meta["bf.unit_id"] != "" {
			drains.Go(func() error {
				rows, err := c.runBeads(drainCtx, "--metadata-field", "gc.drain_member_id="+row.ID)
				nested[i] = rows
				return err
			})
		}
	}
	if err := drains.Wait(); err != nil {
		_ = reads.Wait()
		return err
	}
	gates := map[string]apigen.RunGate{}
	current := currentWorkflowRoots(string(detail.Run.Kind), *rootBead)
	var failed *failedStep
	for i, row := range related {
		m := row.Meta
		if root := m["gc.root_bead_id"]; root != "" {
			if _, known := roots[root]; !known {
				roots[root] = m["bf.unit_id"]
			}
		}
		for _, workflow := range nested[i] {
			if workflow.Meta["gc.kind"] == "workflow" {
				roots[workflow.ID] = m["bf.unit_id"]
			}
		}
	}
	for root := range roots {
		readSteps(root)
	}
	if err := reads.Wait(); err != nil {
		return err
	}
	for root, unit := range roots {
		steps := stepsOf[root]
		// When each attempt's own work closed, by logical step and attempt: the
		// check runs then, so it times an attempt whose check bead was reaped.
		attemptClosed := map[string]string{}
		reasons := attemptReasons(steps)
		for _, row := range steps {
			if logical := row.Meta["gc.logical_bead_id"]; logical != "" && row.Meta["gc.kind"] == "" && row.Closed != "" {
				attemptClosed[logical+"/"+row.Meta["gc.attempt"]] = row.Closed
			}
		}
		for _, row := range steps {
			m := row.Meta
			if current[root] && failedControl(row) {
				if step := (failedStep{root: root, unit: unit, row: row, reason: reasons[row.ID]}); step.later(failed) {
					failed = &step
				}
			}
			switch m["gc.kind"] {
			case "check":
				attempt, _ := strconv.Atoi(m["gc.attempt"])
				retries, _ := strconv.Atoi(m["gc.check_infra_retry"])
				g := apigen.RunGate{Id: row.ID, Step: m["gc.step_id"], Unit: unit, Attempt: attempt, Status: row.Status, Outcome: m["gc.outcome"], Stdout: m["gc.stdout"], Stderr: m["gc.stderr"], Truncated: m["gc.truncated"] == "true", InfrastructureRetries: retries, RecordedAt: row.Created}
				gates[fmt.Sprintf("%s/%s/%d", root, g.Step, attempt)] = g
			case "ralph":
				// gc may reap individual check beads after workflow finalization.
				// Its logical step retains the per-attempt verdict log, with
				// gc's reason but no time: only the last attempt of a closed
				// step is known to end when the step closed. orderGates places
				// the others after the attempt before them.
				var log []struct {
					Attempt string
					Outcome string
					Reason  string
				}
				if raw := m["gc.attempt_log"]; raw != "" {
					if err := json.Unmarshal([]byte(raw), &log); err != nil {
						return asUpstream("gc.attempt_log", err)
					}
				}
				for i, entry := range log {
					n, err := strconv.Atoi(entry.Attempt)
					if err != nil {
						return asUpstream("gc.attempt_log", err)
					}
					key := fmt.Sprintf("%s/%s/%d", root, m["gc.step_id"], n)
					if _, exists := gates[key]; !exists {
						at := attemptClosed[row.ID+"/"+entry.Attempt]
						if i == len(log)-1 && row.Status == "closed" {
							at = row.Closed
						}
						gates[key] = apigen.RunGate{Id: row.ID, Step: m["gc.step_id"], Unit: unit, Attempt: n, Status: "closed", Outcome: entry.Outcome, Stderr: entry.Reason, RecordedAt: at}
					}
				}
			}
		}
		if rootBead.Status != "closed" && meta["bf.abort_requested"] != "true" {
			addPendingGateControls(root, unit, steps, gates)
		}
	}
	// Ordinary attempt beads survive the engine reaping its ephemeral checks.
	for _, row := range related {
		m := row.Meta
		if m["bf.kind"] != "gate_attempt" {
			continue
		}
		attempt, err := strconv.Atoi(m["bf.gate_attempt"])
		if err != nil {
			return asUpstream("gate attempt", err)
		}
		exit, err := strconv.Atoi(m["bf.gate_exit"])
		if err != nil {
			return asUpstream("gate exit", err)
		}
		root, step := m["bf.gate_root"], m["bf.gate_step"]
		key := fmt.Sprintf("%s/%s/%d", root, step, attempt)
		g := gates[key]
		g.Id, g.Attempt, g.Step, g.Unit = row.ID, attempt, step, m["bf.gate_unit"]
		g.Status = row.Status
		if value := m["bf.gate_infra_retries"]; value != "" {
			retries, err := strconv.Atoi(value)
			if err != nil {
				return asUpstream("gate infrastructure retries", err)
			}
			g.InfrastructureRetries = retries
		}
		switch exit {
		case 0:
			g.Outcome = "pass"
		case 75:
			g.Outcome = "error"
		default:
			g.Outcome = "fail"
		}
		g.Stdout, g.Stderr, g.Truncated = m["bf.gate_stdout"], m["bf.gate_stderr"], m["bf.gate_truncated"] == "true"
		g.RecordedAt = firstNonempty(row.Created, g.RecordedAt)
		gates[key] = g
	}
	// Operator records outlive the native check and its iteration.
	last := make(map[string]string)
	for _, row := range related {
		m := row.Meta
		if m["bf.kind"] != "gate_action" {
			continue
		}
		attempt, err := strconv.Atoi(m["bf.gate_attempt"])
		if err != nil {
			return asUpstream("gate action", err)
		}
		key := fmt.Sprintf("%s/%s/%d", m["bf.gate_root"], m["bf.gate_step"], attempt)
		stamp := row.Created + "/" + row.ID
		if last[key] >= stamp {
			continue
		}
		last[key] = stamp
		g := gates[key]
		if g.Id == "" {
			g.Id, g.Step, g.Unit, g.Attempt = row.ID, m["bf.gate_step"], m["bf.gate_unit"], attempt
			g.Status, g.Outcome = "closed", m["bf.operator_outcome"]
			g.RecordedAt = row.Created
		}
		g.Operator, g.OperatorAction, g.OperatorReason = m["bf.operator"], m["bf.operator_action"], m["bf.operator_reason"]
		if g.OperatorAction == "skip" {
			g.Status, g.Outcome, g.ControlId = "closed", "skipped", ""
		}
		gates[key] = g
	}
	failure := runFailure(failed, gates)
	detail.Gates = orderGates(gates)
	setTrackUnits(detail, related)
	setRunNextAction(detail, *rootBead, related, failure)
	detail.Stages = runStages(detail, *rootBead, related)
	return nil
}

// Gas City's compact exec gates keep the attempt number on the agent
// iteration. Its logical step remains open until the verification is settled.
func addPendingGateControls(root, unit string, steps []runBead, gates map[string]apigen.RunGate) {
	open := make(map[string]bool)
	latest := make(map[string]runBead)
	attempts := make(map[string]int)
	for _, row := range steps {
		m := row.Meta
		if m["gc.kind"] == "ralph" && m["gc.check_mode"] == "exec" && row.Status != "closed" {
			open[row.ID] = true
		}
		logical := m["gc.logical_bead_id"]
		n, _ := strconv.Atoi(m["gc.attempt"])
		if logical != "" && m["gc.kind"] == "" && n > attempts[logical] {
			latest[logical], attempts[logical] = row, n
		}
	}
	for logical, row := range latest {
		m := row.Meta
		if !open[logical] || row.Status != "closed" || m["bf.gate_skip"] == "true" || m["gc.failure_class"] == "hard" || m["gc.outcome"] == "fail" {
			continue
		}
		n, step := attempts[logical], m["gc.step_id"]
		key := fmt.Sprintf("%s/%s/%d", root, step, n)
		g := gates[key]
		if g.Id == "" {
			g = apigen.RunGate{Id: row.ID, Step: step, Attempt: n, Unit: unit, Status: "pending", RecordedAt: row.Created}
		}
		g.ControlId = row.ID
		gates[key] = g
	}
}

// A feature publishes its current generation of planned units when available.
// Ordinary convoys and features awaiting a plan retain native convoy children.
func setPlannedUnits(detail *apigen.RunDetail, rows []runBead, generation string) {
	var units []apigen.Unit
	for _, row := range rows {
		m := row.Meta
		if m["bf.unit_paths"] == "" || m["bf.unit_id"] == "" || m["bf.rework_generation"] != generation {
			continue
		}
		status := m["bf.phase"]
		if status == "" {
			status = row.Status
		}
		unit := apigen.Unit{Id: row.ID, RunId: detail.Run.Id, Assignee: row.Assignee, Status: status, Title: row.Title, Type: row.Type,
			ImplementationRole: m["bf.implementation_role"]}
		if value := m["bf.tester"]; unit.ImplementationRole != "" && (value == "true" || value == "false") {
			selected := value == "true"
			unit.Tester = &selected
		}
		units = append(units, unit)
	}
	if len(units) > 0 {
		sort.Slice(units, func(i, j int) bool { return units[i].Id < units[j].Id })
		detail.Units = units
		detail.Run.UnitIds = nil
		for _, u := range units {
			detail.Run.UnitIds = append(detail.Run.UnitIds, u.Id)
		}
	}
}

// gateStepOrder ranks a run's gate steps in lifecycle order, for attempts
// recorded at the same moment.
var gateStepOrder = map[string]int{"clarify": 1, "answers": 2, "plan": 3, "review": 4, "solo": 5, "implement": 5, "test": 6, "integrate": 7}

// orderGates lists gate attempts in the order they were recorded and numbers
// the rounds of each step: a step that ran again in a new workflow (another
// design revision, a rework) restarts its attempts there. gates are keyed
// root/step/attempt.
func orderGates(gates map[string]apigen.RunGate) []apigen.RunGate {
	type entry struct {
		root string
		at   time.Time
		gate apigen.RunGate
	}
	entries := make([]entry, 0, len(gates))
	for key, gate := range gates {
		root, _, _ := strings.Cut(key, "/")
		at, _ := time.Parse(time.RFC3339Nano, gate.RecordedAt)
		entries = append(entries, entry{root, at, gate})
	}
	// An attempt known only from its step's attempt log has no time of its
	// own. Attempts of one step in one workflow happen in order, so it sorts
	// just after the attempt before it, or else just before the one after it.
	attempts := map[string][]int{}
	for i, e := range entries {
		group := e.root + "\x00" + e.gate.Unit + "\x00" + e.gate.Step
		attempts[group] = append(attempts[group], i)
	}
	for _, list := range attempts {
		sort.Slice(list, func(i, j int) bool { return entries[list[i]].gate.Attempt < entries[list[j]].gate.Attempt })
		var floor time.Time
		for _, i := range list {
			if entries[i].at.IsZero() {
				entries[i].at = floor
			} else if entries[i].at.After(floor) {
				floor = entries[i].at
			}
		}
		var ceiling time.Time
		for k := len(list) - 1; k >= 0; k-- {
			if i := list[k]; entries[i].at.IsZero() {
				entries[i].at = ceiling
			} else {
				ceiling = entries[i].at
			}
		}
	}
	stepOf := func(g apigen.RunGate) string { return g.Unit + "\x00" + g.Step }
	// A step's rounds follow the order its workflows first recorded an attempt.
	type workflow struct {
		root string
		at   time.Time
	}
	rounds := map[string][]workflow{}
	for _, e := range entries {
		list := rounds[stepOf(e.gate)]
		i := slices.IndexFunc(list, func(w workflow) bool { return w.root == e.root })
		if i < 0 {
			rounds[stepOf(e.gate)] = append(list, workflow{e.root, e.at})
		} else if e.at.Before(list[i].at) {
			list[i].at = e.at
		}
	}
	round := map[string]int{} // step + root
	for step, list := range rounds {
		sort.Slice(list, func(i, j int) bool {
			if !list[i].at.Equal(list[j].at) {
				return list[i].at.Before(list[j].at)
			}
			return list[i].root < list[j].root
		})
		for i, w := range list {
			round[step+"\x00"+w.root] = i + 1
		}
	}
	for i := range entries {
		entries[i].gate.Round = round[stepOf(entries[i].gate)+"\x00"+entries[i].root]
	}
	sort.Slice(entries, func(i, j int) bool {
		a, b := entries[i].gate, entries[j].gate
		if !entries[i].at.Equal(entries[j].at) {
			return entries[i].at.Before(entries[j].at)
		}
		if a.Unit != b.Unit {
			return a.Unit < b.Unit
		}
		if ra, rb := gateStepOrder[a.Step], gateStepOrder[b.Step]; ra != rb {
			return ra < rb
		}
		if a.Step != b.Step {
			return a.Step < b.Step
		}
		if a.Round != b.Round {
			return a.Round < b.Round
		}
		if a.Attempt != b.Attempt {
			return a.Attempt < b.Attempt
		}
		return a.Id < b.Id
	})
	ordered := make([]apigen.RunGate, 0, len(entries))
	for _, e := range entries {
		ordered = append(ordered, e.gate)
	}
	return ordered
}
