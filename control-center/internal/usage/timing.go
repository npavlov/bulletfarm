package usage

import (
	"bufio"
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// Where the time of a finished run went, from recorded facts only:
//
//   - a step's control bead (gc.kind ralph) and its attempts: when each was
//     created, claimed and closed, and what blocked it;
//   - when each run of a gate started and ended: the file its gate writes
//     (lib/gate-retry.rb), else the gate's record and lock file;
//   - the beads the operator's commands create (answers, a design revision, a
//     resume, rework or update request) and the operator's gate decisions.
//
// Time these facts do not explain is unknown, with the reason.

type timeKind int

// In the order that decides a moment of the run at which steps of parallel
// units did different things.
const (
	timeAgent timeKind = iota
	timeGate
	timePerson
	timeUnknown
	timeGC
	timeKinds
)

const (
	reasonNoRecords   = "Gas City no longer has the step records of this run."
	reasonNoAttempt   = "The record of an agent's attempt is gone."
	reasonNoClaim     = "When an agent claimed the attempt was not recorded."
	reasonGateStart   = "When the gate started was not recorded."
	reasonGateEnd     = "When the gate ended was not recorded."
	reasonGateMissing = "Neither the start nor the end of the gate was recorded."
	reasonQuestions   = "When the questions were ready was not recorded."
)

// span is one stretch of time in whole Unix seconds, bd's precision.
type span struct {
	from, to int64
	kind     timeKind
	reason   string
}

// timeline is one step's spans, each starting where the one before it ended,
// so they always add up to the step's elapsed time.
type timeline struct {
	start, at int64
	spans     []span
}

func (t *timeline) until(to int64, kind timeKind, reason string) {
	if to > t.at {
		t.spans = append(t.spans, span{t.at, to, kind, reason})
		t.at = to
	}
}

type timingBead struct {
	ID       string                     `json:"id"`
	Type     string                     `json:"issue_type"`
	Created  time.Time                  `json:"created_at"`
	Started  *time.Time                 `json:"started_at"`
	Closed   *time.Time                 `json:"closed_at"`
	Metadata map[string]json.RawMessage `json:"metadata"`
	Deps     []struct {
		Type string `json:"type"`
		On   string `json:"depends_on_id"`
	} `json:"dependencies"`
}

// value is a scalar metadata field; bd keeps numbers and booleans as such.
func (b timingBead) value(key string) string {
	raw := b.Metadata[key]
	if len(raw) == 0 || string(raw) == "null" {
		return ""
	}
	var text string
	if json.Unmarshal(raw, &text) != nil {
		text = string(raw)
	}
	return text
}

func (b timingBead) closed() int64 { return unixOf(b.Closed) }

// claimed is when an agent took the attempt, zero when that is not recorded.
func (b timingBead) claimed() int64 {
	if at, err := time.Parse(time.RFC3339Nano, b.value("gc.claimed_at")); err == nil {
		return at.Unix()
	}
	return unixOf(b.Started)
}

func unixOf(t *time.Time) int64 {
	if t == nil || t.IsZero() {
		return 0
	}
	return t.Unix()
}

// timingBeads is every bead of a rig with the lookups timing needs.
type timingBeads struct {
	byID     map[string]timingBead
	attempts map[string][]timingBead // by control, in attempt order
	actions  map[string][]timingBead // operator gate decisions, by attempt
	controls map[string][]timingBead // by run
	answers  map[string][]timingBead // by run
	records  map[string][]timingBead // assignments and requests, by run
	cityDir  string
}

// ImportTimings works out the time of the given finished runs whose steps are
// in this rig's store, and records it. It returns the runs it found no steps
// of. Nothing is read when there are no runs to time.
func ImportTimings(ctx context.Context, r gcexec.Runner, rig, cityDir string, st *store.Store, runs []store.FinishedRun) ([]store.FinishedRun, error) {
	if len(runs) == 0 {
		return nil, nil
	}
	var args []string
	if rig != "" {
		args = append(args, "--rig", rig)
	}
	out, err := r.Run(ctx, append(args, "bd", "list", "--all", "--include-ephemeral", "--limit", "0", "--json")...)
	if err != nil {
		return runs, err
	}
	var rows []timingBead
	if err := json.Unmarshal(out, &rows); err != nil {
		return runs, fmt.Errorf("decode step records: %w", err)
	}
	beads := indexTimingBeads(rows, cityDir)
	var missing []store.FinishedRun
	for _, run := range runs {
		timing, ok := beads.runTiming(run)
		if !ok {
			missing = append(missing, run)
			continue
		}
		if err := st.RecordRunTiming(ctx, run, timing); err != nil {
			return runs, err
		}
	}
	return missing, nil
}

// NoTiming is the timing of a run whose steps no store holds any more.
func NoTiming(run store.FinishedRun) apigen.RunTiming {
	from, to := runBounds(run, 0)
	return assembleTiming(from, to, nil, []span{{from, to, timeUnknown, reasonNoRecords}})
}

func indexTimingBeads(rows []timingBead, cityDir string) *timingBeads {
	b := &timingBeads{byID: map[string]timingBead{}, attempts: map[string][]timingBead{}, actions: map[string][]timingBead{},
		controls: map[string][]timingBead{}, answers: map[string][]timingBead{}, records: map[string][]timingBead{}, cityDir: cityDir}
	for _, row := range rows {
		b.byID[row.ID] = row
	}
	for _, row := range rows {
		run := b.runOf(row)
		switch kind := row.value("gc.kind"); {
		case kind == "ralph":
			b.controls[run] = append(b.controls[run], row)
		case row.value("gc.logical_bead_id") != "" && (kind == "" || kind == "task"):
			control := row.value("gc.logical_bead_id")
			b.attempts[control] = append(b.attempts[control], row)
		case row.value("bf.action") == "answers" && kind == "":
			b.answers[run] = append(b.answers[run], row)
		case row.value("bf.kind") == "gate_action":
			attempt := row.value("bf.gate_control")
			b.actions[attempt] = append(b.actions[attempt], row)
		case row.value("bf.kind") == "gate_attempt" || row.value("gc.root_bead_id") != "" || row.ID == run:
		case run != "":
			b.records[run] = append(b.records[run], row)
		}
	}
	for _, list := range b.attempts {
		slices.SortFunc(list, func(x, y timingBead) int { return cmp.Compare(attemptNumber(x), attemptNumber(y)) })
	}
	return b
}

func attemptNumber(b timingBead) int {
	n, _ := strconv.Atoi(b.value("gc.attempt"))
	return n
}

// member is the unit assignment a drained workflow works on.
func (b *timingBeads) member(row timingBead) timingBead {
	return b.byID[b.byID[row.value("gc.root_bead_id")].value("gc.drain_member_id")]
}

func (b *timingBeads) runOf(row timingBead) string {
	return cmp.Or(row.value("bf.review_id"), row.value("bf.run_id"), b.member(row).value("bf.run_id"))
}

func runBounds(run store.FinishedRun, first int64) (int64, int64) {
	from, to := first, first
	if at, err := time.Parse(time.RFC3339Nano, run.StartedAt); err == nil {
		from = at.Unix()
	}
	if at, err := time.Parse(time.RFC3339Nano, run.FinishedAt); err == nil {
		to = at.Unix()
	}
	if from == 0 {
		from = to
	}
	return from, max(from, to)
}

// stepTime is one row of the report being built.
type stepTime struct {
	step, unit, outcome string
	attempts            int
	timeline
	failed bool
	// worked is when the step's last attempt closed: what its gate creates
	// afterwards continues the run without a person.
	worked int64
	root   string
}

func (b *timingBeads) runTiming(run store.FinishedRun) (apigen.RunTiming, bool) {
	var steps []stepTime
	for _, control := range b.controls[run.ID] {
		if step, ok := b.stepTiming(control); ok {
			steps = append(steps, step)
		}
	}
	if len(steps) == 0 {
		return apigen.RunTiming{}, false
	}
	for _, answers := range b.answers[run.ID] {
		if step, ok := b.answersTiming(answers); ok {
			steps = append(steps, step)
		}
	}
	sortSteps := func() {
		slices.SortStableFunc(steps, func(x, y stepTime) int {
			return cmp.Or(cmp.Compare(x.start, y.start), cmp.Compare(x.at, y.at), cmp.Compare(x.unit, y.unit), cmp.Compare(x.step, y.step))
		})
	}
	sortSteps()
	from, to := runBounds(run, steps[0].start)
	waits, gaps := b.between(run.ID, steps, from, to)
	steps = append(steps, waits...)
	sortSteps()
	return assembleTiming(from, to, steps, gaps), true
}

// ready is when nothing held the attempt any more: it was created and what
// blocks it, or the unit it works on, had closed. A blocker that closed after
// the claim did not hold it.
func (b *timingBeads) ready(attempt timingBead) int64 {
	at, limit := attempt.Created.Unix(), attempt.claimed()
	if limit == 0 {
		limit = attempt.closed()
	}
	for _, row := range []timingBead{attempt, b.member(attempt)} {
		for _, dep := range row.Deps {
			closed := b.byID[dep.On].closed()
			if dep.Type == "blocks" && closed > at && (limit == 0 || closed <= limit) {
				at = closed
			}
		}
	}
	return at
}

func (b *timingBeads) stepTiming(control timingBead) (stepTime, bool) {
	name := control.value("gc.step_id")
	step := stepTime{step: name[strings.LastIndex(name, ".")+1:], outcome: control.value("gc.outcome"), root: control.value("gc.root_bead_id"),
		unit: cmp.Or(control.value("bf.unit_id"), b.member(control).value("bf.unit_id"))}
	step.failed = step.outcome == "fail"
	end := control.closed()
	attempts := b.attempts[control.ID]
	// gc settles a step that never ran as skipped: it took no time.
	if end == 0 || step.outcome == "skipped" && !slices.ContainsFunc(attempts, func(a timingBead) bool { return a.claimed() > 0 }) {
		return stepTime{}, false
	}
	verdicts := attemptVerdicts(control)
	step.attempts = max(len(attempts), len(verdicts))
	if len(attempts) == 0 {
		step.start = control.Created.Unix()
		step.at = step.start
		step.until(end, timeUnknown, reasonNoAttempt)
		return step, true
	}
	step.start = b.ready(attempts[0])
	step.at = step.start
	for i, attempt := range attempts {
		number := attemptNumber(attempt)
		if i == 0 && number > 1 || i > 0 && number > attemptNumber(attempts[i-1])+1 {
			step.until(attempt.Created.Unix(), timeUnknown, reasonNoAttempt)
		}
		step.until(attempt.Created.Unix(), timeGC, "")
		closed := attempt.closed()
		if closed == 0 {
			closed = end
		}
		if claimed := attempt.claimed(); claimed > 0 {
			step.until(min(claimed, closed), timeGC, "")
			step.until(closed, timeAgent, "")
		} else if attempt.value("gc.session_id") != "" {
			step.until(closed, timeUnknown, reasonNoClaim)
		} else {
			step.until(closed, timeGC, "")
		}
		step.worked = closed
		next := end
		if i+1 < len(attempts) {
			next = attempts[i+1].Created.Unix()
		}
		b.gateTiming(&step.timeline, control, attempt, verdicts[number], next)
	}
	step.until(end, timeGC, "")
	return step, true
}

// attemptVerdicts are the outcomes gc logged on the step, by attempt.
func attemptVerdicts(control timingBead) map[int]string {
	var log []struct{ Attempt, Outcome string }
	_ = json.Unmarshal([]byte(control.value("gc.attempt_log")), &log)
	verdicts := map[int]string{}
	for _, entry := range log {
		if n, err := strconv.Atoi(entry.Attempt); err == nil {
			verdicts[n] = entry.Outcome
		}
	}
	return verdicts
}

// gateTiming adds the runs of an attempt's gate, up to when gc moved on.
func (b *timingBeads) gateTiming(t *timeline, control, attempt timingBead, verdict string, next int64) {
	record := b.byID[attempt.ID+"-gate"]
	recorded := int64(0)
	if record.ID != "" {
		recorded = record.Created.Unix()
	}
	var skipped, retried []int64
	for _, action := range b.actions[attempt.ID] {
		if action.value("bf.operator_action") == "skip" {
			skipped = append(skipped, action.Created.Unix())
		} else {
			retried = append(retried, action.Created.Unix())
		}
	}
	// gc cuts a gate off at the step's timeout.
	cut := int64(0)
	if verdict == "timeout" {
		if limit, err := time.ParseDuration(control.value("gc.check_timeout")); err == nil {
			cut = int64(limit / time.Second)
		}
	}
	runs := gateRuns(b.cityDir, b.runOf(attempt), attempt.ID, recorded)
	for i, run := range runs {
		before := timeGC
		// The operator's rerun is recorded once it ended.
		if i > 0 && slices.ContainsFunc(retried, func(at int64) bool { return at >= run[0] && (i+1 == len(runs) || at < runs[i+1][0]) }) {
			before = timePerson
		}
		t.until(min(run[0], next), before, "")
		switch {
		case run[1] > 0:
			t.until(min(run[1], next), timeGate, "")
		case cut > 0:
			t.until(min(run[0]+cut, next), timeGate, "")
		case i+1 == len(runs):
			t.until(next, timeUnknown, reasonGateEnd)
		default:
			t.until(min(runs[i+1][0], next), timeUnknown, reasonGateEnd)
		}
	}
	if len(runs) == 0 {
		outcome := attempt.value("gc.outcome")
		settled := (outcome == "fail" || outcome == "canceled" || outcome == "skipped") && attempt.value("bf.gate_halted") != "true"
		switch {
		case recorded > 0:
			t.until(min(recorded, next), timeUnknown, reasonGateStart)
		case !settled:
			// gc runs no check on an attempt that already failed.
			t.until(next, timeUnknown, reasonGateMissing)
		}
	}
	for _, at := range skipped {
		t.until(min(at, next), timePerson, "")
	}
}

// gateRuns reads when the gate of an attempt ran: start and end, the end zero
// when it was not recorded. A gate from before the file has its record, made
// when it ended, and the lock file it opened when it started and never wrote.
func gateRuns(cityDir, run, attempt string, recorded int64) [][2]int64 {
	if cityDir == "" || attempt != filepath.Base(attempt) || run != filepath.Base(run) {
		return nil
	}
	dir := filepath.Join(cityDir, ".gc", "bulletfarm")
	if file, err := os.Open(filepath.Join(dir, "gate-times", attempt+".log")); err == nil {
		defer file.Close()
		var runs [][2]int64
		for lines := bufio.NewScanner(file); lines.Scan(); {
			word, text, _ := strings.Cut(lines.Text(), " ")
			at, err := time.Parse(time.RFC3339Nano, text)
			if err != nil {
				continue
			}
			if word == "start" {
				runs = append(runs, [2]int64{at.Unix(), 0})
			} else if word == "end" && len(runs) > 0 {
				runs[len(runs)-1][1] = at.Unix()
			}
		}
		if len(runs) > 0 {
			return runs
		}
	}
	lock, err := os.Lstat(filepath.Join(dir, "receipts", run, "gate-logs", attempt+"-gate.lock"))
	if err != nil || !lock.Mode().IsRegular() {
		return nil
	}
	start := lock.ModTime().Unix()
	if recorded > 0 && start > recorded {
		return nil // Opened again for another run: the first one's start is lost.
	}
	return [][2]int64{{start, recorded}}
}

// answersTiming is the wait for answers to the clarifying questions: from the
// close of the step that asked them to the close of the parked answers step.
func (b *timingBeads) answersTiming(answers timingBead) (stepTime, bool) {
	root := answers.value("gc.root_bead_id")
	step := stepTime{step: "answers", outcome: cmp.Or(answers.value("gc.outcome"), "answered"), root: root}
	end := answers.closed()
	if end == 0 {
		return stepTime{}, false
	}
	step.worked = end
	for _, control := range b.controls[b.runOf(answers)] {
		if control.value("gc.root_bead_id") == root && strings.HasSuffix(control.value("gc.step_id"), "clarify") {
			if step.start = control.closed(); step.start == 0 || step.start >= end {
				return stepTime{}, false // Nothing was asked.
			}
			step.at = step.start
			step.until(end, timePerson, "")
			return step, true
		}
	}
	step.start = answers.Created.Unix()
	step.at = step.start
	step.until(end, timeUnknown, reasonQuestions)
	return step, len(step.spans) > 0
}

// between explains the time no step covers. It is a wait for a person when a
// reviewed design waited for approval, a step had stopped the run, or the
// next thing recorded is an operator's request; it ends with the first bead
// the operator's command made. The rest is Gas City moving to the next step.
func (b *timingBeads) between(run string, steps []stepTime, from, to int64) (waits []stepTime, gaps []span) {
	meta := b.byID[run]
	feature := meta.value("bf.flow") != ""
	at := from
	gap := func(until int64) {
		if until <= at {
			return
		}
		next := timingBead{}
		for _, record := range b.records[run] {
			if made := record.Created.Unix(); made >= at && made <= until && (next.ID == "" || record.Created.Before(next.Created)) {
				next = record
			}
		}
		var last stepTime
		stopped := false
		for _, step := range steps {
			if step.at > at {
				continue
			}
			if step.at >= last.at {
				last = step
			}
			if step.failed && !b.continued(run, step, at) {
				stopped = true
			}
		}
		request := strings.TrimSuffix(next.value("bf.kind"), "_request")
		name := ""
		switch {
		case request != next.value("bf.kind"):
			name = request
		case feature && stopped:
			name = "resume"
		case last.step == "review" && last.outcome == "pass" && meta.value("bf.mode") == "manual":
			name = "approval"
		}
		person := at
		if name != "" {
			person = until
			if next.ID != "" {
				person = next.Created.Unix()
			}
		}
		if person > at {
			wait := stepTime{step: name, timeline: timeline{start: at, at: at}}
			wait.until(person, timePerson, "")
			waits = append(waits, wait)
		}
		if until > person {
			gaps = append(gaps, span{person, until, timeGC, ""})
		}
	}
	for _, step := range steps {
		gap(min(step.start, to))
		at = max(at, step.at)
	}
	gap(to)
	return waits, gaps
}

// continued reports whether something was created for the run after the
// step's last work and before the time given: its gate, or an operator since,
// moved the run on.
func (b *timingBeads) continued(run string, step stepTime, before int64) bool {
	return slices.ContainsFunc(b.records[run], func(record timingBead) bool {
		at := record.Created.Unix()
		return at >= step.worked && at < before
	})
}

type timeSplit [timeKinds]int64

// assembleTiming clamps everything to the run and gives each moment of it to
// one kind.
func assembleTiming(from, to int64, steps []stepTime, gaps []span) apigen.RunTiming {
	timing := apigen.RunTiming{ElapsedSeconds: to - from, UnknownReasons: []string{}, Steps: []apigen.StepTiming{}}
	all := slices.Clone(gaps)
	rounds := map[string]int64{}
	for _, step := range steps {
		start, end := max(step.start, from), min(step.at, to)
		if end <= start {
			continue
		}
		var split timeSplit
		var reasons []string
		for _, s := range step.spans {
			all = append(all, s)
			if seconds := min(s.to, to) - max(s.from, from); seconds > 0 {
				split[s.kind] += seconds
				if s.reason != "" && !slices.Contains(reasons, s.reason) {
					reasons = append(reasons, s.reason)
				}
			}
		}
		rounds[step.step+"\x00"+step.unit]++
		timing.Steps = append(timing.Steps, apigen.StepTiming{Step: step.step, Unit: step.unit, Round: rounds[step.step+"\x00"+step.unit],
			Attempts: int64(step.attempts), Outcome: step.outcome, StartedAt: formatUnix(start), FinishedAt: formatUnix(end), ElapsedSeconds: end - start,
			AgentSeconds: split[timeAgent], GateSeconds: split[timeGate], PersonSeconds: split[timePerson], GcSeconds: split[timeGC],
			UnknownSeconds: split[timeUnknown], UnknownReason: strings.Join(reasons, " ")})
	}
	edges := []int64{from, to}
	for _, s := range all {
		for _, edge := range []int64{s.from, s.to} {
			if edge > from && edge < to {
				edges = append(edges, edge)
			}
		}
	}
	slices.Sort(edges)
	edges = slices.Compact(edges)
	var split timeSplit
	for i := 1; i < len(edges); i++ {
		best := span{kind: timeGC}
		for _, s := range all {
			if s.from < edges[i] && s.to > edges[i-1] && s.kind < best.kind {
				best = s
			}
		}
		split[best.kind] += edges[i] - edges[i-1]
		if best.reason != "" && !slices.Contains(timing.UnknownReasons, best.reason) {
			timing.UnknownReasons = append(timing.UnknownReasons, best.reason)
		}
	}
	timing.AgentSeconds, timing.GateSeconds, timing.PersonSeconds = split[timeAgent], split[timeGate], split[timePerson]
	timing.GcSeconds, timing.UnknownSeconds = split[timeGC], split[timeUnknown]
	return timing
}

func formatUnix(at int64) string { return time.Unix(at, 0).UTC().Format(time.RFC3339) }
