package usage

import (
	"context"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

const demoClaimsCmd = "--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json"

// overheadTranscript is a session that starts before its claim (10:00:55),
// works inside it (10:02) and answers a closing turn after the claimed step
// closed (10:10).
const overheadTranscript = `{"type":"assistant","timestamp":"2026-03-01T10:00:55Z","message":{"id":"start","model":"fixture","usage":{"input_tokens":5}}}
{"type":"assistant","timestamp":"2026-03-01T10:02:00Z","message":{"id":"work","model":"fixture","usage":{"input_tokens":10,"output_tokens":2}}}
{"type":"assistant","timestamp":"2026-03-01T10:10:00Z","message":{"id":"closing","model":"fixture","usage":{"output_tokens":7}}}
`

func claimJSON(id, session, claimed, closed, run, unit, tier string) string {
	meta := fmt.Sprintf(`"gc.claimed_at":%q,"gc.session_id":%q`, claimed, session)
	if run != "" {
		meta += fmt.Sprintf(`,"bf.run_id":%q`, run)
	}
	if unit != "" {
		meta += fmt.Sprintf(`,"bf.unit_id":%q`, unit)
	}
	if tier != "" {
		meta += fmt.Sprintf(`,"bf.tier":%q`, tier)
	}
	closedAt := ""
	if closed != "" {
		closedAt = fmt.Sprintf(`,"closed_at":%q`, closed)
	}
	return fmt.Sprintf(`{"id":%q,"status":"closed"%s,"metadata":{%s}}`, id, closedAt, meta)
}

type usageRowState struct {
	run, unit, attempt, tier string
	overhead                 bool
}

func usageRowOf(t *testing.T, st *store.Store, source string) usageRowState {
	t.Helper()
	var r usageRowState
	if err := st.DB.QueryRow(`SELECT run_id,unit_id,attempt_id,tier,overhead<>0 FROM token_usage WHERE source_ref=?`, source).
		Scan(&r.run, &r.unit, &r.attempt, &r.tier, &r.overhead); err != nil {
		t.Fatalf("%s: %v", source, err)
	}
	return r
}

// A session's responses outside its claim become the run and role's session
// overhead only when the session has ended and claimed exactly one step in
// its life, for every track; otherwise they stay unattributed.
func TestSessionOverheadAttribution(t *testing.T) {
	ctx := context.Background()
	cases := []struct {
		name, role, status string
		claims             []string
		start, closing     usageRowState
	}{
		{name: "feature unit", role: "backend", status: "closed",
			claims: []string{claimJSON("step-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "run-a", "api", "standard")},
			start:  usageRowState{"run-a", "api", "step-1", "standard", true}, closing: usageRowState{"run-a", "api", "step-1", "standard", true}},
		{name: "code review lane", role: "reviewer", status: "closed",
			claims: []string{claimJSON("lane-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "cv-9", "security", "standard")},
			start:  usageRowState{"cv-9", "security", "lane-1", "standard", true}, closing: usageRowState{"cv-9", "security", "lane-1", "standard", true}},
		{name: "manual QA without a tier", role: "manual-qa", status: "closed",
			claims: []string{claimJSON("qa-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "run-q", "qa", "")},
			start:  usageRowState{"run-q", "qa", "qa-1", "", true}, closing: usageRowState{"run-q", "qa", "qa-1", "", true}},
		{name: "two claims in its life", role: "backend", status: "closed",
			claims: []string{claimJSON("step-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "run-a", "api", "standard"),
				claimJSON("step-2", "gc-s", "2026-03-01T10:20:00Z", "2026-03-01T10:30:00Z", "run-a", "ui", "standard")}},
		{name: "claim names no run", role: "backend", status: "closed",
			claims: []string{claimJSON("step-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "", "", "")}},
		{name: "live session", role: "backend", status: "open",
			claims: []string{claimJSON("step-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "run-a", "api", "standard")}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			projects := claudeHome(t)
			writeFile(t, filepath.Join(projects, "-srv-demo", "k-s.jsonl"), overheadTranscript)
			st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
			if err != nil {
				t.Fatal(err)
			}
			defer st.Close()
			f := gcexec.NewFake()
			f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[]}`)
			f.Set(sessionBeadsCmd, fmt.Sprintf(`[{"id":"gc-s","status":%q,"metadata":{"template":"demo/bulletfarm.%s","provider":"claude","session_key":"k-s","work_dir":"/srv/demo"}}]`, tc.status, tc.role))
			f.Set(demoClaimsCmd, "["+strings.Join(tc.claims, ",")+"]")
			if err := Import(ctx, f, "demo", st); err != nil {
				t.Fatal(err)
			}
			if got := usageRowOf(t, st, "start"); got != tc.start {
				t.Fatalf("start: %+v, want %+v", got, tc.start)
			}
			if got := usageRowOf(t, st, "closing"); got != tc.closing {
				t.Fatalf("closing turn: %+v, want %+v", got, tc.closing)
			}
			if got := usageRowOf(t, st, "work"); got.overhead || !strings.HasPrefix(tc.claims[0], `{"id":"`+got.attempt+`"`) {
				t.Fatalf("claimed work marked as overhead: %+v", got)
			}
		})
	}
}

// A live session is decided once it ends; usage recorded as unattributed by
// an earlier import moves at the next one, without its transcript.
func TestSessionOverheadDecidedWhenTheSessionEnds(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	transcript := filepath.Join(projects, "-srv-demo", "k-s.jsonl")
	writeFile(t, transcript, overheadTranscript)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[]}`)
	bead := `[{"id":"gc-s","status":%q,"metadata":{"template":"demo/bulletfarm.tester","provider":"claude","session_key":"k-s","work_dir":"/srv/demo"}}]`
	f.Set(sessionBeadsCmd, fmt.Sprintf(bead, "open"))
	f.Set(demoClaimsCmd, "["+claimJSON("step-1", "gc-s", "2026-03-01T10:01:00Z", "2026-03-01T10:05:00Z", "run-a", "api", "standard")+"]")
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	if got := usageRowOf(t, st, "closing"); got.run != "" || got.overhead {
		t.Fatalf("live session decided early: %+v", got)
	}
	f.Set(sessionBeadsCmd, fmt.Sprintf(bead, "closed"))
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	want := usageRowState{"run-a", "api", "step-1", "standard", true}
	if got := usageRowOf(t, st, "closing"); got != want {
		t.Fatalf("ended session: %+v, want %+v", got, want)
	}
	if tokens, _, err := st.RunTokens(ctx, "run-a"); err != nil || tokens == nil || *tokens != 24 {
		t.Fatalf("run tokens with overhead: %v %v", tokens, err)
	}

	// An older control center left it unattributed after the final import.
	if _, err := st.DB.Exec(`UPDATE token_usage SET run_id='',unit_id='',attempt_id='',tier='',overhead=0 WHERE overhead<>0`); err != nil {
		t.Fatal(err)
	}
	reads := countCalls(f, demoClaimsCmd)
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	if got := usageRowOf(t, st, "start"); got != want {
		t.Fatalf("recorded unattributed usage: %+v, want %+v", got, want)
	}
	if n := countCalls(f, demoClaimsCmd); n != reads {
		t.Fatalf("a final session's claims were read again: %d", n-reads)
	}
}
