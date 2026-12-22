package usage

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// reviewFixture is a report-only Code Review as gc records it: the review
// bead rv-7 is the run, its workflow was cooked from convoy cv-7, and every
// step names both (bf.review_id and bf.run_id). Lane steps are task beads of
// the lanes workflow, not convoys. Each pooled session claimed one step and
// closed when it was done.
func reviewFixture(t *testing.T) (*gcexec.Fake, string, []string) {
	t.Helper()
	projects := claudeHome(t)
	transcripts := []string{
		filepath.Join(projects, "-srv-reviews-rv-7", "k-lane.jsonl"),
		filepath.Join(projects, "-srv-reviews-rv-7", "k-final.jsonl"),
	}
	// The first response comes before the claim: the session is starting.
	writeFile(t, transcripts[0], `{"type":"assistant","timestamp":"2026-02-01T10:00:50Z","message":{"id":"lane-0","model":"sonnet-fixture","usage":{"input_tokens":5}}}
{"type":"assistant","timestamp":"2026-02-01T10:01:30Z","message":{"id":"lane-1","model":"sonnet-fixture","usage":{"input_tokens":10,"output_tokens":3,"cache_read_input_tokens":100}}}
{"type":"assistant","timestamp":"2026-02-01T10:04:00Z","message":{"id":"lane-2","model":"sonnet-fixture","usage":{"input_tokens":7,"cache_creation_input_tokens":20}}}
`)
	writeFile(t, transcripts[1], `{"type":"assistant","timestamp":"2026-02-01T10:08:00Z","message":{"id":"final-1","model":"opus-fixture","usage":{"input_tokens":30,"output_tokens":9}}}
`)
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[]}`)
	f.Set(sessionBeadsCmd, `[
	  {"id":"gc-lane","status":"closed","metadata":{"template":"ledger/bulletfarm.reviewer","provider":"claude","session_key":"k-lane","work_dir":"/srv/reviews/rv-7"}},
	  {"id":"gc-final","status":"closed","metadata":{"template":"ledger/bulletfarm.review-final","provider":"claude","session_key":"k-final","work_dir":"/srv/reviews/rv-7"}}]`)
	list := "--rig ledger bd list --all --include-ephemeral --limit 0 "
	f.Set(list+"--has-metadata-key gc.session_id --json", `[
	  {"id":"lane-step","status":"closed","closed_at":"2026-02-01T10:05:00Z","metadata":{"gc.claimed_at":"2026-02-01T10:01:00Z","gc.session_id":"gc-lane","gc.step_id":"correctness","gc.root_bead_id":"lanes-root",
	    "bf.review_phase":"lane","bf.review_id":"rv-7","bf.lane":"correctness","bf.run_id":"cv-7","bf.unit_id":"correctness","bf.tier":"standard"}},
	  {"id":"final-step","status":"closed","closed_at":"2026-02-01T10:09:00Z","metadata":{"gc.claimed_at":"2026-02-01T10:07:00Z","gc.session_id":"gc-final","gc.step_id":"final","gc.root_bead_id":"review-root",
	    "bf.review_phase":"final","bf.review_id":"rv-7","bf.run_id":"cv-7","bf.unit_id":"final","bf.tier":"strong"}}]`)
	f.Set(list+"--id lanes-root,review-root --json", `[
	  {"id":"lanes-root","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-review-lanes"}},
	  {"id":"review-root","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-review","gc.input_convoy_id":"cv-7","gc.var.review_bead":"rv-7"}}]`)
	return f, list, transcripts
}

// Code Review usage is attributed to the review bead the operator sees, then
// to the lane or phase, role and model, from the sessions' closed beads.
func TestImportAttributesCodeReviewToTheReviewBead(t *testing.T) {
	ctx := context.Background()
	f, _, _ := reviewFixture(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := Import(ctx, f, "ledger", st); err != nil {
		t.Fatal(err)
	}
	tests := []struct {
		source, run, unit, role, model, tier string
		tokens                               int64
		overhead                             bool
	}{
		// Before the claim, in a session that claimed only this lane: the
		// lane's session overhead.
		{"lane-0", "rv-7", "correctness", "reviewer", "sonnet-fixture", "standard", 5, true},
		{"lane-1", "rv-7", "correctness", "reviewer", "sonnet-fixture", "standard", 113, false},
		{"lane-2", "rv-7", "correctness", "reviewer", "sonnet-fixture", "standard", 27, false},
		{"final-1", "rv-7", "final", "review-final", "opus-fixture", "strong", 39, false},
	}
	for _, tc := range tests {
		t.Run(tc.source, func(t *testing.T) {
			var run, unit, role, model, tier string
			var tokens int64
			var overhead bool
			err := st.DB.QueryRow(`SELECT run_id,unit_id,role,model,tier,input_tokens+output_tokens+cache_read_tokens+cache_write_tokens,overhead<>0
				FROM token_usage WHERE source_ref=?`, tc.source).Scan(&run, &unit, &role, &model, &tier, &tokens, &overhead)
			if err != nil || run != tc.run || unit != tc.unit || role != tc.role || model != tc.model || tier != tc.tier || tokens != tc.tokens || overhead != tc.overhead {
				t.Fatalf("got %s/%s/%s/%s/%s %d overhead %v (%v)", run, unit, role, model, tier, tokens, overhead, err)
			}
		})
	}
	var attempts int
	if err := st.DB.QueryRow(`SELECT COUNT(*) FROM usage_attempts WHERE run_id='rv-7' AND formula LIKE 'bulletfarm-review%'`).Scan(&attempts); err != nil || attempts != 2 {
		t.Fatalf("attempts under the review: %d %v", attempts, err)
	}
	if tokens, _, err := st.RunTokens(ctx, "rv-7"); err != nil || tokens == nil || *tokens != 184 {
		t.Fatalf("run tokens: %v %v", tokens, err)
	}
	if tokens, _, err := st.RunTokens(ctx, "cv-7"); err != nil || tokens != nil {
		t.Fatalf("usage left under the convoy: %v %v", tokens, err)
	}
}

// An older control center recorded the review under its convoy and finished
// both sessions. Marked attempts (migration 0008) are read from their claims
// once more, and their usage moves to the review without the transcripts,
// which may be gone by now.
func TestImportBackfillsReviewUsageRecordedUnderTheConvoy(t *testing.T) {
	ctx := context.Background()
	f, list, transcripts := reviewFixture(t)
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := Import(ctx, f, "ledger", st); err != nil {
		t.Fatal(err)
	}
	if _, err := st.DB.Exec(`UPDATE token_usage SET run_id='cv-7' WHERE run_id='rv-7';
		UPDATE usage_attempts SET run_id='cv-7', reattribute=1`); err != nil {
		t.Fatal(err)
	}
	for _, p := range transcripts {
		if err := os.Remove(p); err != nil {
			t.Fatal(err)
		}
	}
	if err := Import(ctx, f, "ledger", st); err != nil {
		t.Fatal(err)
	}
	if n := countCalls(f, "session logs gc-lane --tail 1 --json") + countCalls(f, "session logs gc-final --tail 1 --json"); n != 0 {
		t.Fatalf("a final transcript was looked up again %d times", n)
	}
	var moved, left, marked int
	_ = st.DB.QueryRow(`SELECT COUNT(*) FROM token_usage WHERE run_id='rv-7'`).Scan(&moved)
	_ = st.DB.QueryRow(`SELECT COUNT(*) FROM token_usage WHERE run_id='cv-7'`).Scan(&left)
	_ = st.DB.QueryRow(`SELECT COUNT(*) FROM usage_attempts WHERE reattribute<>0 OR run_id<>'rv-7'`).Scan(&marked)
	if moved != 4 || left != 0 || marked != 0 {
		t.Fatalf("moved %d, left %d, still marked %d", moved, left, marked)
	}
	claims := countCalls(f, list+"--has-metadata-key gc.session_id --json")
	if err := Import(ctx, f, "ledger", st); err != nil {
		t.Fatal(err)
	}
	if n := countCalls(f, list+"--has-metadata-key gc.session_id --json"); n != claims {
		t.Fatalf("claims read %d more times for resolved sessions", n-claims)
	}
}

// A live reviewer's current work links to the review run, not its convoy.
func TestCurrentAssignmentOfAReviewStepIsTheReview(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig ledger bd list --all --include-ephemeral --limit 0 --status in_progress --has-metadata-key gc.session_id --json", `[
	  {"id":"lane-step","status":"in_progress","metadata":{"gc.session_id":"gc-lane","gc.step_id":"security","gc.root_bead_id":"lanes-root",
	    "bf.review_id":"rv-7","bf.run_id":"cv-7","bf.unit_id":"security"}}]`)
	current, err := CurrentAssignments(context.Background(), f, "ledger", "")
	if err != nil {
		t.Fatal(err)
	}
	if got := current["gc-lane"]; got != (CurrentAssignment{Bead: "lane-step", Run: "rv-7", Unit: "security"}) {
		t.Fatalf("current assignment: %+v", got)
	}
}
