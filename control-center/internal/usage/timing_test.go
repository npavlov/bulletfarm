package usage

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

const timingBeadsCmd = "--rig demo bd list --all --include-ephemeral --limit 0 --json"

// clock is a time on the day of the invented run.
func clock(hhmmss string) string { return "2026-03-02T" + hhmmss + "Z" }

type beadFixture map[string]any

func fixtureBead(id, created, closed string, meta map[string]any, blockers ...string) beadFixture {
	b := beadFixture{"id": id, "issue_type": "task", "status": "closed", "created_at": clock(created), "metadata": meta}
	if closed != "" {
		b["closed_at"] = clock(closed)
	}
	var deps []map[string]string
	for _, on := range blockers {
		deps = append(deps, map[string]string{"type": "blocks", "depends_on_id": on})
	}
	b["dependencies"] = deps
	return b
}

// step is a control and one attempt of it.
func stepBeads(root, name, run, created, claimed, worked, closed, outcome string, blockers ...string) []beadFixture {
	control := root + "-" + name
	return []beadFixture{
		fixtureBead(control, created, closed, map[string]any{"gc.kind": "ralph", "gc.step_id": name, "gc.root_bead_id": root,
			"bf.run_id": run, "gc.outcome": outcome, "gc.check_timeout": "5m"}),
		fixtureBead(control+"-1", created, worked, map[string]any{"gc.logical_bead_id": control, "gc.step_id": name, "gc.root_bead_id": root,
			"gc.attempt": "1", "gc.claimed_at": clock(claimed), "gc.session_id": "s-" + control, "bf.run_id": run}, blockers...),
	}
}

// gateFile is what a gate leaves of its times (lib/gate-retry.rb).
func gateFile(t *testing.T, city, attempt string, lines ...string) {
	t.Helper()
	var text strings.Builder
	for _, line := range lines {
		word, at, _ := strings.Cut(line, " ")
		text.WriteString(word + " " + strings.TrimSuffix(clock(at), "Z") + ".250Z\n")
	}
	writeFile(t, filepath.Join(city, ".gc", "bulletfarm", "gate-times", attempt+".log"), text.String())
}

func timed(t *testing.T, city string, run store.FinishedRun, beads []beadFixture) (apigen.RunTiming, *store.Store) {
	t.Helper()
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	if _, err := st.DB.Exec(`INSERT INTO runs(id,rig,title,formula,started_at,finished_at) VALUES(?,'demo','Export invoices','bulletfarm-plan',?,?)`,
		run.ID, run.StartedAt, run.FinishedAt); err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(beads)
	if err != nil {
		t.Fatal(err)
	}
	f := gcexec.NewFake()
	f.Set(timingBeadsCmd, string(raw))
	awaiting, err := st.RunsAwaitingTiming(ctx, "demo")
	if err != nil || len(awaiting) != 1 {
		t.Fatalf("awaiting: %+v %v", awaiting, err)
	}
	missing, err := ImportTimings(ctx, f, "demo", city, st, awaiting)
	if err != nil || len(missing) != 0 {
		t.Fatalf("import: %+v %v", missing, err)
	}
	report, err := st.UsageReport(ctx, run.ID, nil)
	if err != nil || report.Execution == nil || report.Execution.Timing == nil {
		t.Fatalf("report: %+v %v", report.Execution, err)
	}
	timing := *report.Execution.Timing
	if sum := timing.AgentSeconds + timing.GateSeconds + timing.GcSeconds + timing.PersonSeconds + timing.UnknownSeconds; sum != timing.ElapsedSeconds ||
		report.Execution.ElapsedSeconds == nil || timing.ElapsedSeconds != *report.Execution.ElapsedSeconds {
		t.Fatalf("the run's parts add up to %d of %d s: %+v", sum, timing.ElapsedSeconds, timing)
	}
	for _, s := range timing.Steps {
		if sum := s.AgentSeconds + s.GateSeconds + s.GcSeconds + s.PersonSeconds + s.UnknownSeconds; sum != s.ElapsedSeconds {
			t.Fatalf("the parts of %s add up to %d of %d s", s.Step, sum, s.ElapsedSeconds)
		}
	}
	return timing, st
}

func split(s apigen.StepTiming) [5]int64 {
	return [5]int64{s.AgentSeconds, s.GateSeconds, s.GcSeconds, s.PersonSeconds, s.UnknownSeconds}
}

func stepOf(t *testing.T, timing apigen.RunTiming, name string, round int64) apigen.StepTiming {
	t.Helper()
	for _, s := range timing.Steps {
		if s.Step == name && s.Round == round {
			return s
		}
	}
	t.Fatalf("no step %s, round %d in %+v", name, round, timing.Steps)
	return apigen.StepTiming{}
}

// A manual full-flow run: questions, a design sent back once, then two units
// of which one fails and is resumed, and the integration. Claim-to-first-
// response is a few seconds per attempt; the waiting is elsewhere.
func TestTimingOfAFinishedRunAddsUp(t *testing.T) {
	city := t.TempDir()
	run := store.FinishedRun{ID: "inv-1", StartedAt: clock("08:00:00"), FinishedAt: clock("12:00:00")}
	record := func(id, created string) beadFixture {
		return fixtureBead(id, created, "12:00:00", map[string]any{"bf.run_id": "inv-1"})
	}
	beads := []beadFixture{{"id": "inv-1", "issue_type": "convoy", "status": "closed", "created_at": run.StartedAt, "closed_at": run.FinishedAt,
		"metadata": map[string]any{"bf.flow": "full", "bf.mode": "manual"}}}
	add := func(more ...beadFixture) { beads = append(beads, more...) }

	// Design, revision 1. The planning step waits for the answers.
	add(record("inv-1-plan-1", "08:00:00"))
	add(stepBeads("w1", "clarify", "inv-1", "08:00:10", "08:00:40", "08:05:40", "08:06:00", "pass")...)
	gateFile(t, city, "w1-clarify-1", "start 08:05:45", "end 08:05:50")
	add(fixtureBead("w1-answers", "08:00:10", "09:06:00", map[string]any{"bf.action": "answers", "bf.run_id": "inv-1", "gc.root_bead_id": "w1", "gc.step_id": "plan.answers"}))
	add(stepBeads("w1", "plan", "inv-1", "08:00:10", "09:07:00", "09:17:00", "09:20:00", "pass", "w1-clarify", "w1-answers")...)
	gateFile(t, city, "w1-plan-1", "start 09:18:00", "end 09:19:30")
	add(record("inv-1-review-1", "09:19:00"))
	add(stepBeads("w2", "review", "inv-1", "09:20:00", "09:21:00", "09:25:00", "09:26:00", "pass")...)
	gateFile(t, city, "w2-review-1", "start 09:25:10", "end 09:25:50")

	// Sent back after 10 minutes. The next revision is planned and approved.
	add(record("inv-1-plan-2", "09:36:00"))
	add(stepBeads("w3", "plan", "inv-1", "09:36:20", "09:40:20", "09:45:20", "09:46:00", "pass")...)
	gateFile(t, city, "w3-plan-1", "start 09:45:20", "end 09:46:00")
	add(record("inv-1-review-2", "09:45:50"))
	add(stepBeads("w4", "review", "inv-1", "09:46:00", "09:46:00", "09:50:00", "09:51:00", "pass")...)
	gateFile(t, city, "w4-review-1", "start 09:50:00", "end 09:51:00")

	// Two units at once. Their workflows drain the unit assignments.
	for _, unit := range []string{"export", "screen"} {
		add(fixtureBead("inv-1-unit-"+unit, "09:55:00", "11:00:00", map[string]any{"bf.run_id": "inv-1", "bf.unit_id": unit}))
		add(fixtureBead("u-"+unit, "09:56:00", "11:00:00", map[string]any{"gc.kind": "workflow", "gc.drain_member_id": "inv-1-unit-" + unit}))
	}
	add(stepBeads("u-export", "implement", "", "09:56:00", "09:56:30", "10:16:30", "10:20:00", "pass")...)
	gateFile(t, city, "u-export-implement-1", "start 10:17:00", "end 10:19:00")
	// gc cut this gate off at its timeout, and the second attempt failed.
	screen := stepBeads("u-screen", "implement", "", "09:56:00", "09:57:00", "10:07:00", "10:30:00", "fail")
	screen[0]["metadata"].(map[string]any)["gc.attempt_log"] = `[{"attempt":"1","outcome":"timeout"},{"attempt":"2","outcome":"fail"}]`
	add(screen...)
	gateFile(t, city, "u-screen-implement-1", "start 10:08:00")
	add(fixtureBead("u-screen-implement-2", "10:14:00", "10:29:00", map[string]any{"gc.logical_bead_id": "u-screen-implement", "gc.step_id": "implement",
		"gc.kind": "task", "gc.root_bead_id": "u-screen", "gc.attempt": 2, "gc.claimed_at": clock("10:15:00"), "gc.session_id": "s", "gc.outcome": "fail"}))

	// The operator resumed the stopped run half an hour later.
	add(fixtureBead("resume", "11:00:00", "11:00:00", map[string]any{"bf.kind": "resume_request", "bf.run_id": "inv-1"}))
	add(stepBeads("w5", "integrate", "inv-1", "11:00:30", "11:01:00", "11:31:00", "12:00:00", "pass")...)
	gateFile(t, city, "w5-integrate-1", "start 11:32:00", "end 11:59:50")

	timing, st := timed(t, city, run, beads)
	for _, c := range []struct {
		step  string
		round int64
		want  [5]int64 // agent, gate, gc, person, unknown
	}{
		{"clarify", 1, [5]int64{300, 5, 45, 0, 0}},
		{"answers", 1, [5]int64{0, 0, 0, 3600, 0}},
		{"plan", 1, [5]int64{600, 90, 150, 0, 0}},
		{"review", 1, [5]int64{240, 40, 80, 0, 0}},
		{"approval", 1, [5]int64{0, 0, 0, 600, 0}},
		{"plan", 2, [5]int64{300, 40, 240, 0, 0}},
		{"approval", 2, [5]int64{0, 0, 0, 240, 0}},
		{"resume", 1, [5]int64{0, 0, 0, 1800, 0}},
		{"integrate", 1, [5]int64{1800, 1670, 100, 0, 0}},
	} {
		if got := split(stepOf(t, timing, c.step, c.round)); got != c.want {
			t.Errorf("%s round %d: %v, want %v", c.step, c.round, got, c.want)
		}
	}
	for _, s := range timing.Steps {
		want := map[string][5]int64{"export": {1200, 120, 120, 0, 0}, "screen": {600 + 840, 300, 60 + 60 + 60 + 60 + 60, 0, 0}}[s.Unit]
		if s.Unit != "" && split(s) != want {
			t.Errorf("unit %s: %v, want %v", s.Unit, split(s), want)
		}
	}
	if timing.PersonSeconds != 3600+600+240+1800 || timing.UnknownSeconds != 0 || len(timing.UnknownReasons) != 0 {
		t.Errorf("run: %+v", timing)
	}
	// Derived once: a finished run is read again only when it finishes again.
	if awaiting, err := st.RunsAwaitingTiming(context.Background(), "demo"); err != nil || len(awaiting) != 0 {
		t.Fatalf("still awaiting %+v %v", awaiting, err)
	}
	if _, err := st.DB.Exec(`UPDATE runs SET finished_at=?`, clock("13:00:00")); err != nil {
		t.Fatal(err)
	}
	if awaiting, err := st.RunsAwaitingTiming(context.Background(), "demo"); err != nil || len(awaiting) != 1 {
		t.Fatalf("a run that finished again: %+v %v", awaiting, err)
	}
	if report, err := st.UsageReport(context.Background(), "inv-1", nil); err != nil || report.Execution.Timing != nil || report.Execution.TimingReason == "" {
		t.Fatalf("timing of the earlier finish: %+v %v", report.Execution, err)
	}
}

func TestTimingSaysWhichFactIsMissing(t *testing.T) {
	run := store.FinishedRun{ID: "inv-2", StartedAt: clock("08:00:00"), FinishedAt: clock("08:20:00")}
	root := beadFixture{"id": "inv-2", "issue_type": "convoy", "status": "closed", "created_at": run.StartedAt, "metadata": map[string]any{"bf.flow": "direct"}}
	attempt := "w-solo-1"
	verdict := fixtureBead(attempt+"-gate", "08:19:00", "08:19:00", map[string]any{"bf.kind": "gate_attempt", "bf.run_id": "inv-2", "bf.gate_iteration": attempt})
	lock := func(t *testing.T, city, at string) {
		path := filepath.Join(city, ".gc", "bulletfarm", "receipts", "inv-2", "gate-logs", attempt+"-gate.lock")
		writeFile(t, path, "")
		opened, err := time.Parse(time.RFC3339, clock(at))
		if err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(path, opened, opened); err != nil {
			t.Fatal(err)
		}
	}
	solo := func() []beadFixture {
		return append([]beadFixture{root}, stepBeads("w", "solo", "inv-2", "08:00:00", "08:01:00", "08:11:00", "08:20:00", "pass")...)
	}
	for name, c := range map[string]struct {
		beads  func() []beadFixture
		files  func(*testing.T, string)
		want   [5]int64
		reason string
	}{
		"a gate from before its times were kept": {func() []beadFixture { return append(solo(), verdict) },
			func(t *testing.T, city string) { lock(t, city, "08:12:00") }, [5]int64{600, 420, 180, 0, 0}, ""},
		"a gate run again since": {func() []beadFixture { return append(solo(), verdict) },
			func(t *testing.T, city string) { lock(t, city, "08:19:30") }, [5]int64{600, 0, 120, 0, 480}, reasonGateStart},
		"no trace of the gate": {solo, func(*testing.T, string) {}, [5]int64{600, 0, 60, 0, 540}, reasonGateMissing},
		"a gate that died": {solo, func(t *testing.T, city string) { gateFile(t, city, attempt, "start 08:12:00") },
			[5]int64{600, 0, 120, 0, 480}, reasonGateEnd},
		"a claim without its time": {func() []beadFixture {
			beads := solo()
			delete(beads[2]["metadata"].(map[string]any), "gc.claimed_at")
			return beads
		}, func(t *testing.T, city string) { gateFile(t, city, attempt, "start 08:11:00", "end 08:20:00") }, [5]int64{0, 540, 0, 0, 660}, reasonNoClaim},
		"no attempt left": {func() []beadFixture { return solo()[:2] }, func(*testing.T, string) {}, [5]int64{0, 0, 0, 0, 1200}, reasonNoAttempt},
		"a gate the operator ran again": {func() []beadFixture {
			return append(solo(), fixtureBead("again", "08:18:30", "08:18:30", map[string]any{"bf.kind": "gate_action", "bf.run_id": "inv-2",
				"bf.gate_control": attempt, "bf.operator_action": "retry"}))
		}, func(t *testing.T, city string) {
			gateFile(t, city, attempt, "start 08:11:00", "end 08:12:00", "start 08:17:00", "end 08:18:00")
		}, [5]int64{600, 120, 180, 300, 0}, ""},
	} {
		t.Run(name, func(t *testing.T) {
			city := t.TempDir()
			c.files(t, city)
			timing, _ := timed(t, city, run, c.beads())
			step := stepOf(t, timing, "solo", 1)
			if split(step) != c.want || step.UnknownReason != c.reason || strings.Join(timing.UnknownReasons, " ") != c.reason {
				t.Fatalf("%v %q, want %v %q", split(step), step.UnknownReason, c.want, c.reason)
			}
		})
	}
	gone := NoTiming(run)
	if gone.UnknownSeconds != 1200 || gone.ElapsedSeconds != 1200 || len(gone.UnknownReasons) != 1 || len(gone.Steps) != 0 {
		t.Fatalf("a run without step records: %+v", gone)
	}
}
