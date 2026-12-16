package usage

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

const sessionBeadsCmd = "bd list --all --include-ephemeral --limit 0 --type session --json"

// claudeHome points Claude's transcript root at a temporary home.
func claudeHome(t *testing.T) string {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("CLAUDE_CONFIG_DIR", "")
	return filepath.Join(home, ".claude", "projects")
}

func writeFile(t *testing.T, path, data string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
}

func countCalls(f *gcexec.Fake, cmd string) int {
	n := 0
	for _, c := range f.Calls() {
		if c == cmd {
			n++
		}
	}
	return n
}

// A pooled architect session ran in a rig whose path contains a space and
// closed before the control center imported it: gc no longer lists it and
// cannot find its transcript, but the closed session bead names both the
// session key and the work directory.
func TestImportEndedSessionInRigPathWithSpace(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	const key = "0b6f3a52-4d7e-4c11-9a0e-5f2d8c7b1e90"
	// Claude replaces every character but a letter or digit, the space too.
	transcript := filepath.Join(projects, "-srv-rigs-demo-platform-copy", key+".jsonl")
	writeFile(t, transcript, `{"type":"user","message":{"content":"irrelevant"}}
{"type":"assistant","timestamp":"2026-01-01T01:00:00Z","message":{"id":"plan-1","model":"opus-fixture","usage":{"input_tokens":10,"output_tokens":2,"cache_read_input_tokens":30}}}
{"type":"assistant","timestamp":"2026-01-01T01:05:00Z","message":{"id":"plan-2","model":"opus-fixture","usage":{"input_tokens":3,"output_tokens":7,"cache_creation_input_tokens":5}}}
`)
	// A live session without a recorded key is still resolved through gc.
	live := filepath.Join(t.TempDir(), "live.jsonl")
	writeFile(t, live, `{"type":"assistant","timestamp":"2026-01-01T02:00:00Z","message":{"id":"review-1","model":"sonnet-fixture","usage":{"input_tokens":4}}}
`)

	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[{"id":"gc-live","rig":"demo","provider":"claude","template":"demo/bulletfarm.design-reviewer","state":"active"}]}`)
	f.Set(sessionBeadsCmd, `[
	  {"id":"gc-ended","status":"closed","closed_at":"2026-01-01T01:10:00Z","metadata":{"template":"demo/bulletfarm.architect","provider":"claude","session_key":"`+key+`","work_dir":"/srv/rigs/demo platform copy","canonical_pool_slot":1}},
	  {"id":"gc-live","status":"open","metadata":{"template":"demo/bulletfarm.design-reviewer","provider":"claude","work_dir":"/srv/rigs/demo platform copy"}},
	  {"id":"gc-unstarted","status":"closed","metadata":{"template":"demo/bulletfarm.tester","provider":"claude","work_dir":"/srv/rigs/demo platform copy"}},
	  {"id":"gc-own","status":"closed","metadata":{"template":"claude","provider":"claude","session_key":"personal"}}]`)
	f.SetResponse("session logs gc-ended --tail 1 --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "no session file found"}})
	f.SetResponse("session logs gc-unstarted --tail 1 --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "no session file found"}})
	logs, _ := json.Marshal(map[string]any{"ok": true, "transcript_path": live})
	f.Set("session logs gc-live --tail 1 --json", string(logs))
	claimsCmd := "--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json"
	f.Set(claimsCmd, `[
	  {"id":"attempt-plan","closed_at":"2026-01-01T01:08:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:59:00Z","gc.session_id":"gc-ended","gc.step_id":"plan","bf.run_id":"run-a"}},
	  {"id":"attempt-review","metadata":{"gc.claimed_at":"2026-01-01T01:59:00Z","gc.session_id":"gc-live","gc.step_id":"review","bf.run_id":"run-a"}}]`)

	for i := 0; i < 2; i++ {
		if err := Import(ctx, f, "demo", st); err != nil {
			t.Fatal(err)
		}
	}
	check := func(want int, q string) {
		t.Helper()
		var n int
		if err := st.DB.QueryRow(q).Scan(&n); err != nil || n != want {
			t.Fatalf("%s: %d, want %d (%v)", q, n, want, err)
		}
	}
	check(3, "SELECT COUNT(*) FROM token_usage")
	check(1, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-ended' AND source_ref='plan-1' AND run_id='run-a' AND role='architect' AND model='opus-fixture' AND attempt_id='attempt-plan' AND input_tokens=10 AND cache_read_tokens=30")
	check(1, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-ended' AND source_ref='plan-2' AND run_id='run-a' AND cache_write_tokens=5")
	check(1, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-live' AND run_id='run-a' AND role='design-reviewer' AND model='sonnet-fixture'")
	check(0, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-own'")
	check(2, "SELECT COUNT(*) FROM usage_attempts")
	// gc was not asked for the transcript found by key; the live session is
	// read on every import.
	if n := countCalls(f, "session logs gc-ended --tail 1 --json"); n != 0 {
		t.Fatalf("asked gc for a transcript found by key %d times", n)
	}
	if n := countCalls(f, "session logs gc-unstarted --tail 1 --json"); n != 1 {
		t.Fatalf("ended session without work or transcript looked up %d times, want 1", n)
	}
	if n := countCalls(f, "session logs gc-live --tail 1 --json"); n != 2 {
		t.Fatalf("live session read %d times, want 2", n)
	}

	// A late flush after the session closed changes the file: it is read
	// again, and the responses already counted are not counted twice.
	appendLine(t, transcript, `{"type":"assistant","timestamp":"2026-01-01T01:07:00Z","message":{"id":"plan-3","model":"opus-fixture","usage":{"output_tokens":1}}}`)
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	check(4, "SELECT COUNT(*) FROM token_usage")
	check(3, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-ended' AND run_id='run-a'")
	check(13, "SELECT SUM(input_tokens) FROM token_usage WHERE session_id='gc-ended'")

	// A transcript removed after its final import keeps its usage.
	if err := os.Remove(transcript); err != nil {
		t.Fatal(err)
	}
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	check(3, "SELECT COUNT(*) FROM token_usage WHERE session_id='gc-ended'")
}

func appendLine(t *testing.T, path, line string) {
	t.Helper()
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if _, err := f.WriteString(line + "\n"); err != nil {
		t.Fatal(err)
	}
}

// Claims unavailable at import time leave the ended session to be read again.
func TestEndedSessionWithoutClaimsIsNotFinal(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	writeFile(t, filepath.Join(projects, "-srv-demo", "k1.jsonl"),
		`{"type":"assistant","timestamp":"2026-01-01T01:00:00Z","message":{"id":"m","model":"fixture","usage":{"input_tokens":1}}}`+"\n")
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[]}`)
	f.Set(sessionBeadsCmd, `[{"id":"gc-a","status":"closed","metadata":{"template":"demo/bulletfarm.tester","provider":"claude","session_key":"k1","work_dir":"/srv/demo"}}]`)
	if err := Import(ctx, f, "demo", st); err == nil || !strings.Contains(err.Error(), "claims for rig demo") {
		t.Fatalf("missing claims not reported: %v", err)
	}
	if prev, ok, err := st.TranscriptImported(ctx, "gc-a"); err != nil || !ok || prev.Final {
		t.Fatalf("import without claims marked final: %+v %v %v", prev, ok, err)
	}
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json",
		`[{"id":"attempt","closed_at":"2026-01-01T01:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:30:00Z","gc.session_id":"gc-a","bf.run_id":"run-b","bf.unit_id":"api"}}]`)
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	var n int
	if err := st.DB.QueryRow("SELECT COUNT(*) FROM token_usage WHERE run_id='run-b' AND unit_id='api' AND role='tester' AND tier='standard'").Scan(&n); err != nil || n != 1 {
		t.Fatalf("late attribution: %d %v", n, err)
	}
	// Final now: an unchanged ended session needs neither claims nor a read.
	f.SetResponse("--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json",
		gcexec.Response{Err: errors.New("rig store offline")})
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatalf("final session read again: %v", err)
	}
}

func TestListSessionsContinuesWithOneSource(t *testing.T) {
	ctx := context.Background()
	f := gcexec.NewFake()
	f.Set(sessionBeadsCmd, `[{"id":"gc-a","status":"closed","metadata":{"template":"demo/bulletfarm.solo","provider":"claude"}}]`)
	sessions, err := listSessions(ctx, f)
	if err == nil || len(sessions) != 1 || sessions[0].Rig != "demo" || !sessions[0].Closed {
		t.Fatalf("sessions %+v, err %v", sessions, err)
	}
	f = gcexec.NewFake()
	if _, err := listSessions(ctx, f); err == nil {
		t.Fatal("no session source reported no error")
	}
}

// gc 1.5.1 answers `session list --json` without an "ok" field; only an
// explicit failure or an answer without sessions is an error.
func TestListedSessionsAnswerShapes(t *testing.T) {
	ctx := context.Background()
	cases := []struct {
		name, answer, fail string
		want               []session
	}{
		{name: "gc 1.5.1", answer: `{"_cache_age_s":0,"sessions":[{"id":"gc-a","template":"demo/bulletfarm.review-triage","state":"closed","work_dir":"/srv/demo"},{"id":"gc-b","template":"bd.dog","state":"active"}]}`,
			want: []session{{ID: "gc-a", Template: "demo/bulletfarm.review-triage", Rig: "demo", WorkDir: "/srv/demo", Closed: true}, {ID: "gc-b", Template: "bd.dog"}}},
		{name: "ok envelope", answer: `{"ok":true,"sessions":[]}`, want: []session{}},
		{name: "explicit failure", answer: `{"ok":false,"error":{"code":"unavailable","message":"session store offline"}}`, fail: "session store offline"},
		{name: "failure without detail", answer: `{"ok":false}`, fail: "gc reported failure"},
		{name: "no sessions", answer: `{"_cache_age_s":0}`, fail: "no sessions"},
		{name: "not JSON", answer: `session list: oops`, fail: "invalid character"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			f := gcexec.NewFake()
			f.Set("session list --state all --json", tc.answer)
			got, err := listedSessions(ctx, f)
			if tc.fail != "" {
				if err == nil || !strings.Contains(err.Error(), tc.fail) {
					t.Fatalf("error %v, want %q", err, tc.fail)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if len(got) != len(tc.want) {
				t.Fatalf("sessions %+v, want %+v", got, tc.want)
			}
			for i := range got {
				if got[i] != tc.want[i] {
					t.Fatalf("session %d: %+v, want %+v", i, got[i], tc.want[i])
				}
			}
		})
	}
}

// A gc 1.5.1 session list with every session known imports without a
// failure, so a real failure is the only thing that reaches the log.
func TestImportAcceptsGC151SessionList(t *testing.T) {
	ctx := context.Background()
	claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[{"id":"gc-dog","template":"bd.dog","state":"closed"}]}`)
	f.Set(sessionBeadsCmd, `[]`)
	if err := Import(ctx, f, "", st); err != nil {
		t.Fatalf("gc 1.5.1 session list reported as a failure: %v", err)
	}
	f.Set("session list --state all --json", `{"ok":false,"error":{"message":"city not running"}}`)
	if err := Import(ctx, f, "", st); err == nil || !strings.Contains(err.Error(), "city not running") {
		t.Fatalf("real failure hidden: %v", err)
	}
}

// The city's own agents work for no rig and no run: gc's maintenance agent is
// counted under its whole name, whichever rig the control center serves
// (bf-1rk.3.23). gc's control dispatcher is no harness, and a city agent
// without a transcript is no failure.
func TestImportCityAgents(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	writeFile(t, filepath.Join(projects, "-srv-city--gc-agents-bd-dog-1", "k-dog.jsonl"),
		`{"type":"assistant","timestamp":"2026-03-01T04:00:10Z","message":{"id":"m1","model":"fixture","usage":{"input_tokens":5,"cache_read_input_tokens":400}}}`+"\n")
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"sessions":[]}`)
	f.Set(sessionBeadsCmd, `[
	  {"id":"hq-dog","status":"closed","metadata":{"template":"bd.dog","provider":"claude","session_key":"k-dog","work_dir":"/srv/city/.gc/agents/bd.dog-1"}},
	  {"id":"hq-silent","status":"open","metadata":{"template":"tools.watcher","provider":"claude"}},
	  {"id":"hq-control","status":"open","metadata":{"template":"core.control-dispatcher","provider":"claude"}},
	  {"id":"other-rig","status":"closed","metadata":{"template":"shop/tools.helper","provider":"claude","session_key":"k-other"}}]`)
	f.Set("bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json",
		`[{"id":"hq-w1","status":"closed","closed_at":"2026-03-01T04:05:00Z","metadata":{"gc.claimed_at":"2026-03-01T04:00:00Z","gc.session_id":"hq-dog"}}]`)
	f.SetResponse("session logs hq-silent --tail 1 --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "no session file found"}})
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	if n := countCalls(f, "session logs hq-control --tail 1 --json"); n != 0 {
		t.Fatalf("looked for the control dispatcher's transcript")
	}
	groups, err := st.Usage(ctx, "role", store.UsageFilter{}, nil)
	if err != nil || len(groups) != 1 || groups[0].Key != "bd.dog" || groups[0].Tokens != 405 {
		t.Fatalf("roles %+v: %v", groups, err)
	}
	groups, err = st.Usage(ctx, "track", store.UsageFilter{}, nil)
	if err != nil || len(groups) != 1 || groups[0].Key != store.CityAgentsTrack {
		t.Fatalf("tracks %+v: %v", groups, err)
	}
}

func TestFindClaudeTranscript(t *testing.T) {
	projects := claudeHome(t)
	if got := claudeProjectDir("/Users/demo/src/web app.v2_beta"); got != "-Users-demo-src-web-app-v2-beta" {
		t.Fatalf("project directory %q", got)
	}
	// gc's own name for the directory is still searched.
	gcNamed := filepath.Join(projects, "-srv-web app", "k-gc.jsonl")
	writeFile(t, gcNamed, "")
	if got := findClaudeTranscript("/srv/web app", "k-gc"); got != gcNamed {
		t.Fatalf("gc-named directory: %q", got)
	}
	// Claude shortens a long path; the unique key still identifies the file.
	elsewhere := filepath.Join(projects, "-shortened-1a2b3c", "k-long.jsonl")
	writeFile(t, elsewhere, "")
	if got := findClaudeTranscript("/srv/"+strings.Repeat("x", 300), "k-long"); got != elsewhere {
		t.Fatalf("unique key elsewhere: %q", got)
	}
	writeFile(t, filepath.Join(projects, "-one", "k-twice.jsonl"), "")
	writeFile(t, filepath.Join(projects, "-two", "k-twice.jsonl"), "")
	for _, key := range []string{"k-twice", "", "../k-gc", "-srv-web app/k-gc", "missing"} {
		if got := findClaudeTranscript("/srv/other", key); got != "" {
			t.Fatalf("key %q resolved to %q", key, got)
		}
	}
}

// Agents share the rig's directory. For a session whose own transcript is not
// there gc names the newest one in it, whose tokens belong to another agent.
func TestAnotherSessionsTranscriptIsNotCounted(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	other := filepath.Join(projects, "-srv-rigs-demo", "other-key.jsonl")
	writeFile(t, other, `{"type":"assistant","timestamp":"2026-01-01T01:00:00Z","message":{"id":"build-1","model":"opus-fixture","usage":{"input_tokens":10}}}
`)
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"sessions":[]}`)
	f.Set(sessionBeadsCmd, `[
	  {"id":"gc-scout","status":"closed","closed_at":"2026-01-01T00:30:00Z","metadata":{"template":"demo/bulletfarm.scout","provider":"claude","session_key":"scout-key","work_dir":"/srv/rigs/demo"}},
	  {"id":"gc-starting","status":"open","metadata":{"template":"demo/bulletfarm.tester","provider":"claude","session_key":"starting-key","work_dir":"/srv/rigs/demo"}}]`)
	answer, _ := json.Marshal(map[string]any{"ok": true, "transcript_path": other})
	f.Set("session logs gc-scout --tail 1 --json", string(answer))
	f.Set("session logs gc-starting --tail 1 --json", string(answer))
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json", `[
	  {"id":"attempt-scout","closed_at":"2026-01-01T00:29:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:01:00Z","gc.session_id":"gc-scout","bf.run_id":"profile-a"}}]`)

	// The ended session's tokens are missing, which is said; the session that
	// has not written yet is no failure.
	err = Import(ctx, f, "demo", st)
	if err == nil || !strings.Contains(err.Error(), "gc-scout") || strings.Contains(err.Error(), "gc-starting") {
		t.Fatalf("import error = %v", err)
	}
	var n int
	if err := st.DB.QueryRow("SELECT COUNT(*) FROM token_usage").Scan(&n); err != nil || n != 0 {
		t.Fatalf("counted %d of another session's responses (%v)", n, err)
	}
}
