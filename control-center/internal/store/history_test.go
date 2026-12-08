package store

import (
	"context"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestImportFinishedHistory(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	f := gcexec.NewFake()
	const prefix = "--rig demo bd list --json --limit 0 "
	f.Set(prefix+"--type convoy --all", `[
	  {"id":"c1","issue_type":"convoy","status":"open","metadata":{"bf.spec_path":"specs/example"},"dependencies":[{"type":"tracks","depends_on_id":"u1"}]},
	  {"id":"qa1","issue_type":"convoy","title":"Manual QA: Example","status":"open","created_at":"2026-01-01T00:00:00Z","metadata":{"bf.qa_source":"c1"},"dependencies":[{"type":"tracks","depends_on_id":"q1"}]},
	  {"id":"c2","issue_type":"convoy","status":"open","metadata":{"bf.spec_path":"specs/later"}},
	  {"id":"system","issue_type":"convoy","status":"closed","metadata":{"gc.synthetic":"true"}}]`)
	const records = `[
	  {"id":"workflow","status":"closed","closed_at":"2026-01-02T00:00:00Z","metadata":{"gc.kind":"workflow","gc.input_convoy_id":"c1","gc.outcome":"pass","gc.formula_name":"build"}},
	  {"id":"qa-workflow","status":"closed","closed_at":"2026-01-03T00:00:00Z","metadata":{"gc.kind":"workflow","gc.input_convoy_id":"qa1","gc.outcome":"pass","gc.formula_name":"bulletfarm-qa"}},
	  {"id":"u1","status":"closed","metadata":{"bf.unit_id":"storage","bf.unit_attempts":2}},
	  {"id":"q1","status":"closed","metadata":{"bf.unit_id":"qa","bf.role":"manual-qa","gc.outcome":"pass"}},
	  {"id":"r1","status":"closed","metadata":{"bf.order_name":"review-example","bf.change_number":"17","bf.forge":"gitlab","bf.repository":"demo/store","bf.verdict":"pass","bf.findings_count":1,"bf.posted":true}}]`
	f.Set(prefix+"--status closed", records)
	for i := 0; i < 2; i++ {
		if err := s.ImportHistory(ctx, f, "demo"); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		"SELECT count(*) FROM runs",
		"SELECT count(*) FROM runs WHERE id='c1' AND rig='demo' AND outcome='pass' AND formula='build'",
		"SELECT count(*) FROM runs WHERE id='qa1' AND outcome='pass' AND formula='bulletfarm-qa' AND started_at='2026-01-01T00:00:00Z'",
		"SELECT count(*) FROM units WHERE run_id='qa1' AND step_ref='qa' AND role='manual-qa'",
		"SELECT count(*) FROM units WHERE run_id='c1' AND step_ref='storage' AND attempts=2",
		"SELECT count(*) FROM reviews WHERE id='r1' AND change_number=17 AND posted=1 AND findings_count=1",
	} {
		var n int
		want := 1
		if q == "SELECT count(*) FROM runs" {
			want = 2
		}
		if err := s.DB.QueryRow(q).Scan(&n); err != nil || n != want {
			t.Fatalf("%s: %d, want %d, %v", q, n, want, err)
		}
	}
	f.Set(prefix+"--status closed", `[
	  {"id":"r1","status":"closed","metadata":{"bf.order_name":"review-example","bf.verdict":"changed"}},
	  {"id":"bad","status":"closed","metadata":{"bf.order_name":"review-other","bf.verdict":"pass","bf.change_number":"invalid"}}]`)
	if err := s.ImportHistory(ctx, f, "demo"); err == nil {
		t.Fatal("invalid historical record accepted")
	}
	var verdict string
	if err := s.DB.QueryRow("SELECT verdict FROM reviews WHERE id='r1'").Scan(&verdict); err != nil || verdict != "pass" {
		t.Fatalf("partial import: %q, %v", verdict, err)
	}
}

func TestReviewHistorySurvivesWatchRemovalAndFailedDispatch(t *testing.T) {
	s := openTemp(t)
	ctx := context.Background()
	f := gcexec.NewFake()
	f.Set("bd list --json --limit 0 --type convoy --all", "[]")
	f.Set("bd list --json --limit 0 --status closed", `[
		{"id":"wf","status":"closed","closed_at":"2026-01-01T12:00:00Z","metadata":{"gc.kind":"workflow","gc.var.review_bead":"r","gc.outcome":"fail","gc.input_convoy_id":"review-convoy"}},
		{"id":"dispatch","status":"closed","closed_at":"2026-01-01T11:00:00Z","metadata":{"bf.order_name":"review-other","bf.review_outcome":"fail"}}]`)
	f.Set("bd list --json --limit 0 --has-metadata-key bf.review_watch --all", `[
		{"id":"r","status":"in_progress","metadata":{"bf.order_name":"review-removed","bf.review_lanes":["tests"],"bf.posted":"true","bf.verdict":"changes_requested","bf.findings_count":2}},
		{"id":"still-active","status":"in_progress","metadata":{"bf.order_name":"review-live"}}]`)
	if err := s.ImportHistory(ctx, f, ""); err != nil {
		t.Fatal(err)
	}
	rows, err := s.ReviewHistory(ctx, "", 10, 0)
	if err != nil || len(rows) != 2 {
		t.Fatalf("%+v %v", rows, err)
	}
	first := rows[0]
	if first.ID != "r" || first.Verdict != "fail" || !first.Posted || first.FindingsCount != 2 || len(first.Lanes) != 1 || first.ReviewedAt != "2026-01-01T12:00:00Z" {
		t.Fatalf("completed workflow: %+v", first)
	}
	if rows[1].ID != "dispatch" || rows[1].Verdict != "fail" {
		t.Fatalf("failed dispatch: %+v", rows[1])
	}
}
