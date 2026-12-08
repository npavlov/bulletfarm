package livestate

import (
	"encoding/json"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// A run records the workflow of each of its stages on the run bead. A
// failure counts only in the workflow the run is currently in: a design
// review that returned the design fails its review step on purpose and the
// run moves on to replanning, and earlier generations keep their failed
// steps after they were superseded.
var currentWorkflows = []struct {
	key    string
	phases []string // nil: any phase of a run of that kind
	kind   string
}{
	{"bf.plan_workflow", []string{"", "preparing", "queuing", "planning", "replanning", "awaiting_answers"}, "feature"},
	{"bf.review_workflow", []string{"reviewing"}, "feature"},
	{"bf.build_workflow", []string{"approved", "implementing", "testing", "integrating"}, "feature"},
	{"bf.qa_workflow", nil, "qa"},
	{"bf.workflow_id", nil, "review"},
	{"bf.lane_workflow_id", nil, "review"},
}

// currentWorkflowRoots returns the workflows whose failure stops the run now.
func currentWorkflowRoots(kind string, root runBead) map[string]bool {
	meta := root.Meta
	if root.Status == "closed" || meta["bf.abort_requested"] == "true" || meta["bf.review_outcome"] != "" {
		return nil
	}
	switch meta["bf.qa_state"] {
	case "done", "blocked", "aborted":
		return nil
	}
	roots := map[string]bool{}
	for _, w := range currentWorkflows {
		id := meta[w.key]
		if id == "" || w.kind != kind || (w.phases != nil && !slices.Contains(w.phases, meta["bf.phase"])) {
			continue
		}
		roots[id] = true
	}
	return roots
}

// failedControl reports whether a workflow row is a finished step control or
// workflow root whose outcome is fail. Individual iterations and checks fail
// on their way to a retry; only the logical step's verdict is final.
func failedControl(row runBead) bool {
	switch row.Meta["gc.kind"] {
	case "ralph", "retry", "workflow":
		return row.Status == "closed" && row.Meta["gc.outcome"] == "fail"
	}
	return false
}

type failedStep struct {
	root, unit string
	row        runBead
}

// later prefers the failure recorded last.
func (f failedStep) later(than *failedStep) bool {
	if than == nil {
		return true
	}
	return firstNonempty(f.row.Closed, f.row.Updated) > firstNonempty(than.row.Closed, than.row.Updated)
}

// runFailure describes a failed step with its attempts and the last gate
// error. gates are keyed root/step/attempt.
func runFailure(step *failedStep, gates map[string]apigen.RunGate) *apigen.RunFailure {
	if step == nil {
		return nil
	}
	m := step.row.Meta
	failure := &apigen.RunFailure{Step: m["gc.step_id"], Unit: step.unit, FailedAt: firstNonempty(step.row.Closed, step.row.Updated)}
	failure.MaxAttempts, _ = strconv.Atoi(m["gc.max_attempts"])
	prefix := step.root + "/" + failure.Step + "/"
	var last apigen.RunGate
	for key, gate := range gates {
		if strings.HasPrefix(key, prefix) && gate.Attempt >= last.Attempt {
			last = gate
		}
	}
	var log []struct{ Reason string }
	if raw := m["gc.attempt_log"]; raw != "" {
		_ = json.Unmarshal([]byte(raw), &log)
	}
	for _, value := range []string{m["gc.failed_attempt"], m["gc.attempt"]} {
		if n, err := strconv.Atoi(value); err == nil && n > 0 {
			failure.Attempts = n
			break
		}
	}
	if failure.Attempts == 0 {
		failure.Attempts = max(len(log), last.Attempt)
	}
	if last.Id != "" {
		failure.GateId = last.Id
	}
	reasons := []string{m["gc.failure_reason"], last.Stderr, last.Stdout}
	if len(log) > 0 {
		reasons = append(reasons, log[len(log)-1].Reason)
	}
	for _, text := range reasons {
		if line := errorLine(text); line != "" {
			failure.Error = line
			break
		}
	}
	if failure.Error == "" {
		failure.Error = "no error output was recorded"
	}
	return failure
}

const errorLineLimit = 300

// errorLine picks the line of a gate's output that says what failed: checks
// print their verdict last, after progress output and gc's own notices.
func errorLine(text string) string {
	lines := strings.Split(strings.TrimSpace(text), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		line := strings.TrimSpace(lines[i])
		if line == "" || strings.HasPrefix(line, "gc bd: answering from") {
			continue
		}
		if utf8.RuneCountInString(line) > errorLineLimit {
			line = string([]rune(line)[:errorLineLimit-1]) + "…"
		}
		return line
	}
	return ""
}

func failureAttempts(f *apigen.RunFailure) string {
	switch {
	case f.MaxAttempts > 0:
		return fmt.Sprintf("%d of %d attempts", f.Attempts, f.MaxAttempts)
	case f.Attempts == 1:
		return "1 attempt"
	default:
		return fmt.Sprintf("%d attempts", f.Attempts)
	}
}

func failureStep(f *apigen.RunFailure) string {
	step := f.Step
	if f.Unit != "" {
		step += " for unit " + f.Unit
	}
	return step
}

// applyFailure reports a failed step as the run's next action. The step is
// over: gc schedules no further attempt and an exec gate cannot be retried or
// skipped once its workflow finished, so the operator fixes the cause and
// starts the work again.
func applyFailure(next *apigen.RunNextAction, f *apigen.RunFailure) {
	next.State = "blocked"
	next.CurrentStep = humanPhase(f.Step) + " failed"
	next.WaitingFor = fmt.Sprintf("The %s step failed after %s: %s", failureStep(f), failureAttempts(f), f.Error)
	next.AdvanceBy = "Operator: read the gate error and fix its cause; no attempt remains, so abort the run and dispatch the spec again"
	next.Holder = ""
	next.LastTransition = "Step " + failureStep(f) + " failed"
	if f.FailedAt != "" {
		next.LastTransitionAt = f.FailedAt
	}
}

// failStage marks the stage the run stopped in as failed.
func failStage(stages []apigen.RunStage, f *apigen.RunFailure) {
	for i := range stages {
		if stages[i].State != stageCurrent && stages[i].State != stageWaiting {
			continue
		}
		stages[i].State = stageFailed
		stages[i].Detail = joinDetail(stages[i].Detail,
			fmt.Sprintf("%s failed after %s: %s", failureStep(f), failureAttempts(f), f.Error))
		return
	}
}
