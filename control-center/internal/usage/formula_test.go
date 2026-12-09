package usage

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// Each attempt records the formula of the workflow its claim belongs to,
// from the root bead: a plan, or a drained unit's own workflow. Attempts of a
// finished session recorded before formulas were get theirs from the claims
// without the transcript being read again.
func TestImportRecordsEachAttemptsWorkflowFormula(t *testing.T) {
	ctx := context.Background()
	projects := claudeHome(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	writeFile(t, filepath.Join(projects, "-srv-demo", "k1.jsonl"),
		`{"type":"assistant","timestamp":"2026-01-01T00:05:00Z","message":{"id":"m1","model":"fixture","usage":{"input_tokens":1}}}`+"\n")
	writeFile(t, filepath.Join(projects, "-srv-demo", "k2.jsonl"),
		`{"type":"assistant","timestamp":"2026-01-01T01:05:00Z","message":{"id":"m2","model":"fixture","usage":{"input_tokens":2}}}`+"\n")
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[]}`)
	f.Set(sessionBeadsCmd, `[
	  {"id":"gc-arch","status":"closed","metadata":{"template":"demo/bulletfarm.architect","provider":"claude","session_key":"k1","work_dir":"/srv/demo"}},
	  {"id":"gc-sec","status":"closed","metadata":{"template":"demo/bulletfarm.security","provider":"claude","session_key":"k2","work_dir":"/srv/demo"}}]`)
	list := "--rig demo bd list --all --include-ephemeral --limit 0 "
	f.Set(list+"--has-metadata-key gc.session_id --json", `[
	  {"id":"plan-step","closed_at":"2026-01-01T00:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:00:00Z","gc.session_id":"gc-arch","gc.step_id":"plan","gc.root_bead_id":"plan-root","bf.run_id":"feat-1"}},
	  {"id":"unit-step","closed_at":"2026-01-01T01:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T01:00:00Z","gc.session_id":"gc-sec","gc.step_id":"implement","gc.root_bead_id":"unit-root"}}]`)
	f.Set(list+"--id plan-root,unit-root --json", `[
	  {"id":"plan-root","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-plan"}},
	  {"id":"unit-root","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-unit-tested","gc.drain_member_id":"member"}}]`)
	f.Set(list+"--id member --json", `[{"id":"member","metadata":{"bf.run_id":"feat-1","bf.unit_id":"filter"}}]`)
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	check := func(want int, q string) {
		t.Helper()
		var n int
		if err := st.DB.QueryRow(q).Scan(&n); err != nil || n != want {
			t.Fatalf("%s: %d, want %d (%v)", q, n, want, err)
		}
	}
	check(1, "SELECT COUNT(*) FROM usage_attempts WHERE id='plan-step' AND run_id='feat-1' AND formula='bulletfarm-plan'")
	check(1, "SELECT COUNT(*) FROM usage_attempts WHERE id='unit-step' AND run_id='feat-1' AND unit_id='filter' AND formula='bulletfarm-unit-tested'")

	// As recorded by an older control center: both sessions are final.
	if _, err := st.DB.Exec(`UPDATE usage_attempts SET formula=NULL`); err != nil {
		t.Fatal(err)
	}
	reads := countCalls(f, "session logs gc-arch --tail 1 --json")
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	check(1, "SELECT COUNT(*) FROM usage_attempts WHERE id='plan-step' AND formula='bulletfarm-plan'")
	check(1, "SELECT COUNT(*) FROM usage_attempts WHERE id='unit-step' AND formula='bulletfarm-unit-tested'")
	check(2, "SELECT COUNT(*) FROM token_usage")
	if countCalls(f, "session logs gc-arch --tail 1 --json") != reads {
		t.Fatal("a final transcript was looked up again")
	}
	// Filled: the claims are not read again for them.
	claims := countCalls(f, list+"--has-metadata-key gc.session_id --json")
	if err := Import(ctx, f, "demo", st); err != nil {
		t.Fatal(err)
	}
	if n := countCalls(f, list+"--has-metadata-key gc.session_id --json"); n != claims {
		t.Fatalf("claims read %d more times for finished sessions", n-claims)
	}
}
