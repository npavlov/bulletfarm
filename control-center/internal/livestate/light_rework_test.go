package livestate

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const scheduled = `{"run_id":"demo-1","phase":"implementing","design_path":"","plan_generation":1}`

// One agent, a note and changed criteria reach the pack's verbs as given, also
// a text that starts with a dash.
func TestLightReworkAndChangedCriteriaReachThePack(t *testing.T) {
	f, ctx := gcexec.NewFake(), context.Background()
	c := &Client{Runner: f}
	digest := strings.Repeat("a", 64)
	criteria := []apigen.CriterionChange{{Original: "Read a value", Changed: "- Read two values"}}
	f.Set("bulletfarm rework demo-1 --note Fix it --light --criterion=Read a value --becomes=- Read two values --json", scheduled)
	if _, err := c.ReworkRun(ctx, "demo-1", apigen.ReworkRequest{Note: "Fix it", Light: true, Criteria: criteria}); err != nil {
		t.Fatal(err)
	}
	f.Set("bulletfarm review-fixes demo-1 --snapshot "+digest+" --comment gitlab-note:1 --finding rv-1:2 --note=Keep the limit --light --criterion=Read a value --becomes=- Read two values --json", scheduled)
	if _, err := c.ApplyReviewFeedback(ctx, "demo-1", apigen.ReviewFeedbackSelection{Snapshot: digest, Comments: []string{"gitlab-note:1"},
		Findings: []string{"rv-1:2"}, Note: "Keep the limit", Light: true, Criteria: criteria}); err != nil {
		t.Fatal(err)
	}
}

func TestReworkRefusesWhatThePackWould(t *testing.T) {
	f, ctx := gcexec.NewFake(), context.Background()
	c := &Client{Runner: f}
	for name, in := range map[string]apigen.ReworkRequest{
		"one agent with units":  {Note: "Fix", Light: true, Units: []string{"view"}},
		"a criterion left open": {Note: "Fix", Criteria: []apigen.CriterionChange{{Original: "Read a value", Changed: " "}}},
	} {
		if _, err := c.ReworkRun(ctx, "demo-1", in); err == nil {
			t.Errorf("%s was accepted", name)
		}
	}
	for name, in := range map[string]apigen.ReviewFeedbackSelection{
		"nothing selected":  {Note: "Fix"},
		"no finding ID":     {Findings: []string{"--light"}},
		"a finding twice":   {Findings: []string{"rv-1:2", "rv-1:2"}},
		"a note over 8 KiB": {Findings: []string{"rv-1:2"}, Note: strings.Repeat("a", 8193)},
	} {
		in.Snapshot = strings.Repeat("a", 64)
		if _, err := c.ApplyReviewFeedback(ctx, "demo-1", in); err == nil {
			t.Errorf("%s was accepted", name)
		}
	}
	if calls := f.Calls(); len(calls) != 0 {
		t.Fatalf("refused requests ran %v", calls)
	}
}

func TestLightRoundOfAFullRun(t *testing.T) {
	light := func(phase string) beadFields {
		return beadFields{"bf.flow": "full", "bf.mode": "automatic", "bf.phase": phase, "bf.plan_generation": "1", "bf.pr_number": "42",
			"bf.rework_light": "true", "bf.rework_units": "[]", "bf.rework_generation": "1", "bf.build_workflow": "wf"}
	}
	const before = "questions=skipped(not requested) design=done(revision 1) design_review=done approval=skipped(automatic) "
	for phase, want := range map[string]string{
		"implementing":   before + "implement=current(one agent) test=skipped(light rework) integrate=skipped(light rework) draft=pending(update #42)",
		"rework_queuing": before + "implement=current(one agent, rework queued) test=skipped(light rework) integrate=skipped(light rework) draft=pending(update #42)",
	} {
		detail := apigen.RunDetail{Run: apigen.Run{Id: "demo-1", Kind: "feature", Status: "open"}}
		if got := renderStages(runStages(&detail, runBead{ID: "demo-1", Status: "open", Meta: light(phase)}, nil)); got != want {
			t.Errorf("%s\n got: %s\nwant: %s", phase, got, want)
		}
	}
	offer := failureResume(light("implementing"), &apigen.RunFailure{Step: "bulletfarm-direct.solo"})
	if offer == nil || offer.ResumeStep != apigen.RunResumeResumeStepSolo {
		t.Fatalf("a failed light round offers %+v, want Solo", offer)
	}
	for phase, want := range map[string]bool{"implementing": true, "updating": false} {
		var run apigen.Run
		applyRunType(&run, featureConvoy{runBead: runBead{ID: "demo-1", Status: "open", Meta: light(phase)}})
		if run.LightRework != want {
			t.Errorf("%s: lightRework %v, want %v", phase, run.LightRework, want)
		}
	}
}

func TestCriteriaChangesKeepTheOriginal(t *testing.T) {
	got := criteriaChanges(`[{"original":"Read a value","changed":"Read two values","round":2,"at":"2026-01-02T03:04:05Z"}]`)
	if len(got) != 1 || got[0].Original != "Read a value" || got[0].Changed != "Read two values" || got[0].Round != 2 || got[0].At == "" {
		t.Fatalf("changes = %+v", got)
	}
	if criteriaChanges("") != nil || criteriaChanges("{") != nil {
		t.Fatal("a run without a readable record has changes")
	}
}

// A finished review of a run's own change names that run, so that its findings
// can go to rework; the review opens without it when the run cannot be read.
func TestReviewNamesTheRunThatPublishedItsChange(t *testing.T) {
	const head = "abcdefabcdefabcdefabcdefabcdefabcdefabcd"
	city := t.TempDir()
	dir := filepath.Join(city, ".gc", "bulletfarm", "reviews", "demo", "rv-1")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	report := `{"head_sha":"` + head + `","findings":[{"file":"service.go","side":"new","line":12,"severity":"high","confidence":"high","claim":"The limit is ignored.","evidence":"Read it.","suggested_fix":"Check it."}]}`
	if err := os.WriteFile(filepath.Join(dir, "report.json"), []byte(report), 0o600); err != nil {
		t.Fatal(err)
	}
	const list = "--rig demo bd list --all --include-ephemeral --include-gates --limit 0 --json "
	read := func(features string) *apigen.ReviewRun {
		f := gcexec.NewFake()
		f.Set("--rig demo bd show --include-dependents --json --id=rv-1", `[{"id":"rv-1","title":"Review example-org/widgets #7","status":"closed","metadata":{"bf.review_watch":"w","bf.order_name":"review-widgets","bf.forge":"github","bf.host":"github.com","bf.repository":"example-org/widgets","bf.change_number":7,"bf.head_sha":"`+head+`","bf.review_outcome":"pass","bf.verdict":"changes_requested","bf.posted":false,"bf.workflow_id":"wf"}}]`)
		f.Set(list+"--metadata-field bf.run_id=rv-1", "[]")
		f.Set(list+"--metadata-field gc.root_bead_id=wf", "[]")
		if features != "" {
			f.Set(list+"--metadata-field bf.pr_number=7", features)
		}
		detail, err := (&Client{Runner: f, Rig: "demo", CityDir: city}).GetRun(context.Background(), "rv-1")
		if err != nil {
			t.Fatal(err)
		}
		return detail.Review
	}
	run := func(id, url string) string {
		return `{"id":"` + id + `","status":"closed","metadata":{"bf.flow":"full","bf.pr_number":7,"bf.pr_url":"` + url + `","bf.published_head":"` + head + `"}}`
	}
	got := read("[" + run("other", "https://github.com/example-org/gadgets/pull/7") + "," + run("demo-1", "https://github.com/Example-Org/widgets/pull/7") + "]")
	if got.FeatureRunId != "demo-1" || got.FeaturePublishedHead != head {
		t.Fatalf("review = %+v", got)
	}
	if got := read(""); got.FeatureRunId != "" || len(got.Findings) != 1 {
		t.Fatalf("review without its run = %+v", got)
	}
}
