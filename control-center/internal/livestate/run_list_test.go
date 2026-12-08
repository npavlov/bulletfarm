package livestate

import (
	"context"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// gc's synthetic input convoys (formula cook --attach) are bookkeeping, not runs.
func TestListRunsIdentifiesTypesSourcesAndLegacyMetadata(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig app bd list --type convoy --include-ephemeral --brief --skip-labels --limit 0 --json", `{"issues":[
		{"id":"bf-feature","title":"Export records","status":"open"},
		{"id":"bf-qa","title":"Manual QA: Export records","status":"in_progress"},
		{"id":"bf-legacy","title":"Older run","status":"open"},
		{"id":"bf-synth","title":"input convoy for bf-feature-plan-1","status":"open"}
	]}`)
	f.Set("--rig app bd list --has-metadata-key bf.review_watch --brief --limit 0 --json", `[
		{"id":"bf-review","title":"Review example/widgets #7","status":"in_progress","metadata":{"bf.review_watch":"github/github.com/example/widgets"}}
	]`)
	f.Set("--rig app bd show --include-dependents --json --id=bf-feature --id=bf-legacy --id=bf-qa --id=bf-review --id=bf-synth", `[
		{"id":"bf-feature","title":"Export records","status":"open","labels":["owned"],"created_at":"2026-01-02T03:04:05Z","metadata":{"bf.flow":"full","bf.spec_ref":"specs/export"},"dependents":[{"id":"one","dependency_type":"parent-child","status":"closed"},{"id":"two","dependency_type":"parent-child","status":"open"}]},
		{"id":"bf-qa","title":"Manual QA: Export records","status":"in_progress","metadata":{"bf.qa_source":"bf-feature"}},
		{"id":"bf-review","title":"Review example/widgets #7","status":"in_progress","metadata":{"bf.review_watch":"github/github.com/example/widgets","bf.order_name":"review-widgets","bf.forge":"github","bf.host":"github.com","bf.repository":"example/widgets","bf.change_number":7}},
		{"id":"bf-legacy","title":"Older run","status":"open","metadata":{}},
		{"id":"bf-synth","title":"input convoy for bf-feature-plan-1","status":"open","metadata":{"gc.synthetic":"true"}}
	]`)
	runs, err := (&Client{Runner: f, Rig: "app"}).ListRuns(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(runs) != 4 {
		t.Fatalf("runs = %+v", runs)
	}
	byID := map[string]string{}
	for _, run := range runs {
		byID[run.Id] = string(run.Kind)
	}
	if byID["bf-feature"] != "feature" || byID["bf-qa"] != "qa" || byID["bf-review"] != "review" || byID["bf-legacy"] != "legacy" {
		t.Fatalf("run kinds = %+v", byID)
	}
	if runs[0].Source != "specs/export" || runs[0].CreatedAt != "2026-01-02T03:04:05Z" || runs[0].Progress.Closed != 1 || runs[0].Progress.Total != 2 {
		t.Fatalf("feature = %+v", runs[0])
	}
	if runs[2].SourceRunId != "bf-feature" {
		t.Fatalf("QA = %+v", runs[2])
	}
	if runs[3].SourceUrl != "https://github.com/example/widgets/pull/7" || runs[3].OrderName != "review-widgets" {
		t.Fatalf("review = %+v", runs[3])
	}
}

// A QA run is listed with the title of the feature it tests, not its id.
func TestQAFeatureTitle(t *testing.T) {
	for title, want := range map[string]string{
		"Manual QA: Feature: csv-export": "csv-export",
		"AI Manual QA: Export records":   "Export records",
		"Manual QA:":                     "",
		"Feature: csv-export":            "",
		"Exercise export":                "",
	} {
		if got := qaFeatureTitle(title); got != want {
			t.Errorf("qaFeatureTitle(%q) = %q, want %q", title, got, want)
		}
	}
}
