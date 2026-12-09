package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const beadList = "bd list --all --include-ephemeral --include-gates --limit 0 --json "

func TestAutomationRunsFromReviewIntakes(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(beadList+"--has-metadata-key bf.order_name", `[
		{"id":"rv-1","status":"closed","created_at":"2026-12-01T10:00:00Z","closed_at":"2026-12-01T10:30:00Z","metadata":{"bf.order_name":"review-widgets","bf.review_outcome":"pass","bf.review_finished_at":"2026-12-01T10:20:00Z","bf.change_number":"7","bf.forge":"github","bf.host":"github.com","bf.repository":"example/widgets"}},
		{"id":"rv-2","status":"in_progress","created_at":"2026-12-02T09:00:00Z","metadata":{"bf.order_name":"review-widgets","bf.change_number":"8"}},
		{"id":"rv-3","status":"closed","created_at":"2026-11-30T09:00:00Z","closed_at":"2026-11-30T09:10:00Z","metadata":{"bf.order_name":"review-other","bf.review_outcome":"fail"}},
		{"id":"rv-4","status":"closed","created_at":"2026-11-30T08:00:00Z","closed_at":"2026-11-30T08:10:00Z","metadata":{"bf.order_name":"review-other","bf.review_outcome":"cancel"}},
		{"id":"bad-time","status":"open","created_at":"","metadata":{"bf.order_name":"review-other"}}
	]`)
	runs, err := (&Client{Runner: f}).AutomationRuns(context.Background(), "review")
	if err != nil {
		t.Fatal(err)
	}
	widgets := runs["review-widgets"]
	if len(widgets) != 2 || widgets[0].Id != "rv-2" || widgets[0].Outcome != apigen.AutomationOutcomeRunning || widgets[0].FinishedAt != nil || widgets[0].ChangeNumber != 8 {
		t.Fatalf("running review first: %+v", widgets)
	}
	done := widgets[1]
	if done.Outcome != apigen.AutomationOutcomePassed || done.FinishedAt == nil || done.FinishedAt.Format("15:04") != "10:20" ||
		done.ChangeUrl != "https://github.com/example/widgets/pull/7" {
		t.Fatalf("finished review: %+v", done)
	}
	at, outcome, id := LastActivity(widgets)
	if at == nil || at.Format("2006-01-02T15:04") != "2026-12-02T09:00" || outcome != apigen.AutomationOutcomeRunning || id != "rv-2" {
		t.Fatalf("last activity: %v %s %s", at, outcome, id)
	}
	other := runs["review-other"]
	if len(other) != 2 || other[0].Outcome != apigen.AutomationOutcomeFailed || other[1].Outcome != apigen.AutomationOutcomeCanceled {
		t.Fatalf("failed then canceled, unreadable times left out: %+v", other)
	}
	if at, outcome, id := LastActivity(nil); at != nil || outcome != "" || id != "" {
		t.Fatal("no runs, no activity")
	}
}

func TestAutomationRunsFromQAConvoys(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(beadList+"--type convoy --has-metadata-key bf.qa_order", `[
		{"id":"qa-a","status":"closed","created_at":"2026-12-01T10:00:00Z","closed_at":"2026-12-01T11:00:00Z","metadata":{"bf.qa_order":"qa-widgets","bf.qa_state":"done","bf.qa_change_number":"12","bf.qa_change_url":"https://github.com/example/widgets/pull/12","bf.qa_message":"All criteria met."}},
		{"id":"qa-b","status":"closed","created_at":"2026-12-03T10:00:00Z","closed_at":"2026-12-03T10:05:00Z","metadata":{"bf.qa_order":"qa-widgets","bf.qa_state":"blocked"}},
		{"id":"qa-c","status":"closed","created_at":"2026-12-02T10:00:00Z","closed_at":"2026-12-02T10:05:00Z","metadata":{"bf.qa_order":"qa-widgets","bf.qa_state":"running"}}
	]`)
	runs, err := (&Client{Runner: f}).AutomationRuns(context.Background(), "qa")
	if err != nil {
		t.Fatal(err)
	}
	list := runs["qa-widgets"]
	if len(list) != 3 || list[0].Id != "qa-b" || list[0].Outcome != apigen.AutomationOutcomeBlocked ||
		list[1].Outcome != apigen.AutomationOutcomeCanceled || list[2].Outcome != apigen.AutomationOutcomeFinished ||
		list[2].ChangeNumber != 12 || list[2].Summary != "All criteria met." {
		t.Fatalf("QA runs: %+v", list)
	}
	if _, err := (&Client{Runner: f}).AutomationRuns(context.Background(), "other"); err == nil {
		t.Fatal("unknown kind accepted")
	}
}

func TestSweepOrder(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm review-sweep review-widgets --json", `{"order":"review-widgets","status":"started","message":"Started 1 review.","runs":[{"number":7,"runId":"rv-9"}]}`)
	f.Set("bulletfarm qa-sweep qa-widgets --json", `{"order":"qa-widgets","status":"disabled","message":"The automation is disabled.","runs":[]}`)
	f.SetResponse("bulletfarm review-sweep review-missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "review-sweep: No such file or directory @ rb_sysopen - /city/orders/review-missing.toml"}})
	f.Set("bulletfarm review-sweep review-odd --json", `{"order":"review-odd","status":"exploded","message":"","runs":[]}`)
	c := &Client{Runner: f}
	ctx := context.Background()
	got, err := c.SweepOrder(ctx, "review", "review-widgets")
	if err != nil || got.Status != apigen.OrderSweepResultStatusStarted || len(got.Runs) != 1 || got.Runs[0].RunId != "rv-9" {
		t.Fatalf("review sweep: %+v %v", got, err)
	}
	got, err = c.SweepOrder(ctx, "qa", "qa-widgets")
	if err != nil || got.Status != apigen.OrderSweepResultStatusDisabled {
		t.Fatalf("QA sweep: %+v %v", got, err)
	}
	if _, err := c.SweepOrder(ctx, "review", "review-missing"); !errors.Is(err, ErrUnknownOrder) {
		t.Fatalf("missing order: %v", err)
	}
	if _, err := c.SweepOrder(ctx, "review", "--help"); !errors.Is(err, ErrInvalidReviewOrder) {
		t.Fatalf("flag as name: %v", err)
	}
	if _, err := c.SweepOrder(ctx, "qa", "review-widgets"); !errors.Is(err, ErrInvalidQaOrder) {
		t.Fatalf("review name as QA: %v", err)
	}
	var up *UpstreamError
	if _, err := c.SweepOrder(ctx, "review", "review-odd"); !errors.As(err, &up) {
		t.Fatalf("unknown status must be upstream: %v", err)
	}
	// An automation that cannot choose its rig is a setting to fix, named as
	// such, never "Gas City did not complete the request".
	f.SetResponse("bulletfarm qa-sweep qa-two --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2,
		Stderr: "qa-sweep: qa-two: it names no rig and this city has more than one (demo, other): edit it and choose its rig"}})
	_, err = c.SweepOrder(ctx, "qa", "qa-two")
	var action *ActionError
	if !errors.Is(err, ErrInvalidQaOrder) || !errors.As(err, &action) ||
		action.Message != "Could not run the automation: it names no rig and this city has more than one (demo, other): edit it and choose its rig." {
		t.Fatalf("rig problem: %#v", err)
	}
}

func TestDispatchReviewPreviewsUnsavedSettings(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(`bulletfarm review --order review-draft --dry-run --settings {"caps":{},"filters":{},"forge":"github","repository":"example/widgets"} --json`,
		`{"order":"review-draft","status":"preview","changes":[{"number":3,"title":"Example","url":"https://example.org/3","headSha":"abc"}]}`)
	c := &Client{Runner: f}
	ctx := context.Background()
	settings := &apigen.ReviewOrderSettings{Forge: "github", Repository: "example/widgets"}
	got, err := c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-draft", DryRun: true, Settings: settings})
	if err != nil || got.Status != "preview" || len(got.Changes) != 1 {
		t.Fatalf("preview: %+v %v", got, err)
	}
	for _, bad := range []apigen.ReviewDispatchRequest{
		{DryRun: false, Settings: settings},
		{DryRun: true, Change: "7", Settings: settings},
		{DryRun: true, Force: true, Settings: settings},
		{DryRun: true, Settings: &apigen.ReviewOrderSettings{Forge: "github"}},
	} {
		if _, err := c.DispatchReview(ctx, bad); !errors.Is(err, ErrReviewTarget) {
			t.Errorf("%+v: %v", bad, err)
		}
	}
}
