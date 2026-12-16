package livestate

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const rollout = `gc: warning: command "bulletfarm approve" does not declare JSON support; allowing --json pass-through during schema rollout (set GC_JSON_CONTRACT_STRICT=1 to enforce)` + "\n"

func fail(code int, stderr string) gcexec.Response {
	return gcexec.Response{Err: &gcexec.ExitError{ExitCode: code, Stderr: stderr}}
}

func TestActionErrorIsOneSentenceWithTheOutputInDetail(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm approve bf-run-1 --json", fail(1, rollout+"design: bulletfarm: rig profile is unconfirmed\n"))
	_, err := (&Client{Runner: f}).RunDesign(context.Background(), "approve", "bf-run-1", "", "", nil)
	var action *ActionError
	if !errors.Is(err, ErrDesignAction) || !errors.As(err, &action) {
		t.Fatalf("err = %v", err)
	}
	if action.Message != "Could not approve the design: rig profile is unconfirmed." {
		t.Fatalf("message %q", action.Message)
	}
	if strings.Contains(action.Detail, "does not declare JSON support") || strings.Contains(err.Error(), "design action rejected") {
		t.Fatalf("gc noise or sentinel text leaked: %q / %q", action.Detail, err.Error())
	}
	if action.Detail != "gc bulletfarm approve: exit status 1\ndesign: bulletfarm: rig profile is unconfirmed" {
		t.Fatalf("detail %q", action.Detail)
	}
}

func TestActionErrorRejectedLocallyHasNoSentinelPrefix(t *testing.T) {
	_, err := (&Client{Runner: gcexec.NewFake()}).RunDesign(context.Background(), "approve", "../x", "", "", nil)
	if !errors.Is(err, ErrDesignAction) || err.Error() != "Invalid run ID." {
		t.Fatalf("err = %v", err)
	}
}

func TestDispatchNamesTheRunItLeftBehind(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm dispatch specs/report --mode manual --json", fail(1,
		"dispatch: store unavailable\ndispatch: run demo-hwe did not start. Resume with bulletfarm dispatch --resume demo-hwe, or abort it with bulletfarm abort demo-hwe\n"))
	_, err := (&Client{Runner: f}).DispatchRun(context.Background(), apigen.RunDispatch{Spec: "specs/report"})
	var action *ActionError
	if !errors.As(err, &action) {
		t.Fatalf("err = %v", err)
	}
	if action.RunID != "demo-hwe" || action.Message != "Run demo-hwe was recorded but did not start: store unavailable." {
		t.Fatalf("action %+v", action)
	}

	f.SetResponse("bulletfarm dispatch specs/report --mode manual --json", fail(1,
		"dispatch: preflight failed: profile: rig profile is unconfirmed (fix: review it with bulletfarm profile show, verify and approve)\n"))
	_, err = (&Client{Runner: f}).DispatchRun(context.Background(), apigen.RunDispatch{Spec: "specs/report"})
	if !errors.As(err, &action) || action.RunID != "" ||
		action.Message != "Could not start the feature: preflight failed: profile: rig profile is unconfirmed (fix: review it with bulletfarm profile show, verify and approve)." {
		t.Fatalf("refused before a run: %+v", action)
	}
}

func TestManualQANamesTheRunItLeftBehind(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm qa demo-src --json", fail(1,
		"qa: QA preview could not start: The build did not pass its health check within 30 seconds.\nqa: run demo-qa1 did not start. Retry with bulletfarm qa demo-src, or abort it with bulletfarm abort demo-qa1\n"))
	_, err := (&Client{Runner: f}).StartManualQA(context.Background(), "demo-src")
	var action *ActionError
	if !errors.Is(err, ErrQAUnavailable) || !errors.As(err, &action) {
		t.Fatalf("err = %v", err)
	}
	if action.RunID != "demo-qa1" || !strings.HasPrefix(action.Message, "Run demo-qa1 was recorded but did not start: QA preview could not start") {
		t.Fatalf("action %+v", action)
	}

	f.SetResponse("bulletfarm qa demo-src --json", fail(1, "qa: published design differs from accepted design\n"))
	_, err = (&Client{Runner: f}).StartManualQA(context.Background(), "demo-src")
	if !errors.As(err, &action) || action.RunID != "" || action.Message != "Could not start Manual QA: published design differs from accepted design." {
		t.Fatalf("refused before a run: %+v", action)
	}
}

func TestResumeRun(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm resume demo-hwe --json", `{"run_id":"demo-hwe","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":1}`)
	state, err := (&Client{Runner: f}).ResumeRun(context.Background(), "demo-hwe")
	if err != nil || state.RunId != "demo-hwe" || state.Phase != "planning" {
		t.Fatalf("state %+v err %v", state, err)
	}
	if _, err := (&Client{Runner: f}).ResumeRun(context.Background(), "--all"); !errors.Is(err, ErrDesignAction) {
		t.Fatalf("invalid id: %v", err)
	}
}

func TestLocalBuildRefusalNamesItsCause(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm env --host-runtime start demo-fkw --json",
		fail(1, rollout+"bulletfarm: env: the confirmed profile describes no local build; add an [environment] table to it\n"))
	_, err := (&Client{Runner: f}).RunEnvironment(context.Background(), "start", "demo-fkw", "")
	var action *ActionError
	if !errors.Is(err, ErrPreviewUnavailable) || !errors.As(err, &action) {
		t.Fatalf("err = %v", err)
	}
	if action.Message != "Could not start the local build: the confirmed profile describes no local build; add an [environment] table to it." {
		t.Fatalf("message %q", action.Message)
	}

	// gc failing underneath the verb stays an upstream failure.
	f.SetResponse("bulletfarm env --host-runtime start demo-fkw --json", fail(1, "gc: controller unreachable\n"))
	_, err = (&Client{Runner: f}).RunEnvironment(context.Background(), "start", "demo-fkw", "")
	var up *UpstreamError
	if errors.Is(err, ErrPreviewUnavailable) || !errors.As(err, &up) {
		t.Fatalf("err = %v", err)
	}
}

func TestUpstreamDetailDropsGCNoise(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm qa reports bf-run-1 --json", gcexec.Response{
		Stdout: []byte(`{"schema_version":"1","ok":false,"error":{"code":"command_failed","message":"command failed; see stderr for diagnostics","exit_code":1}}`),
		Err:    &gcexec.ExitError{Args: []string{"bulletfarm", "qa", "reports"}, ExitCode: 1, Stderr: rollout + "qa: no published revision\n"},
	})
	_, err := (&Client{Runner: f}).ManualQAHistory(context.Background(), "bf-run-1")
	var up *UpstreamError
	if !errors.As(err, &up) {
		t.Fatalf("err = %v", err)
	}
	if up.Detail != "qa: no published revision" || strings.Contains(up.Error(), "does not declare JSON support") {
		t.Fatalf("detail %q error %q", up.Detail, up.Error())
	}
}

// gc names the bead store that answered before its own error. The operator
// reads the error, not that notice.
func TestActionErrorSkipsTheStoreNotice(t *testing.T) {
	const notice = `gc bd: answering from the rig "demo" store` + "\n"
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm approve demo-x1 --json", fail(1, "design: "+notice+"Issue demo-x1 not found\nHint: this ID may never have existed\n"))
	_, err := (&Client{Runner: f}).RunDesign(context.Background(), "approve", "demo-x1", "", "", nil)
	if err == nil || err.Error() != "Could not approve the design: Issue demo-x1 not found." {
		t.Fatalf("err = %v", err)
	}
	f.SetResponse("bulletfarm env --host-runtime start demo-x1 --json", fail(1, notice+"bulletfarm: env: expected an active convoy\n"))
	_, err = (&Client{Runner: f}).RunEnvironment(context.Background(), "start", "demo-x1", "")
	if err == nil || err.Error() != "Could not start the local build: expected an active convoy." {
		t.Fatalf("err = %v", err)
	}
	f.SetResponse("bulletfarm retry-gate demo-x1 it-1 --operator admin --json", fail(1, "gate action: "+notice+"Issue it-1 not found\n"))
	_, err = (&Client{Runner: f}).GateAction(context.Background(), "demo-x1", "it-1", "retry", "admin", "")
	if err == nil || err.Error() != "Could not retry the gate: Issue it-1 not found." {
		t.Fatalf("err = %v", err)
	}
}

// limitRunner records each command's own time limit and answers nothing.
type limitRunner struct{ limits map[string]time.Duration }

func (r limitRunner) Run(ctx context.Context, args ...string) ([]byte, error) {
	limit, _ := gcexec.TimeLimit(ctx)
	r.limits[args[1]] = limit
	return nil, errors.New("not run")
}

// Approving a design of two units took 40 s on a small city: the default 30 s
// limit reported a failure while the approval went on.
func TestActionsThatCookWorkflowsOutliveTheDefaultLimit(t *testing.T) {
	r := limitRunner{limits: map[string]time.Duration{}}
	c, ctx := &Client{Runner: r}, context.Background()
	_, _ = c.RunDesign(ctx, "approve", "demo-1", "", "", nil)
	_, _ = c.RunDesign(ctx, "send-back", "demo-1", "Split it", "", nil)
	_, _ = c.RunDesign(ctx, "edit", "demo-1", "", "", &apigen.DesignEdit{Content: "# Design", Sha256: "aa"})
	_, _ = c.ReworkRun(ctx, "demo-1", apigen.ReworkRequest{Note: "Fix it"})
	_, _ = c.ApplyReviewFeedback(ctx, "demo-1", apigen.ReviewFeedbackSelection{Snapshot: strings.Repeat("a", 64), Comments: []string{"gitlab-note:1"}})
	_, _ = c.DispatchReview(ctx, apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "7"})
	_, _ = c.ResumeRun(ctx, "demo-1")
	_, _ = c.UpdateRun(ctx, "demo-1")
	_ = c.CleanStaleWorktrees(ctx)
	for _, verb := range []string{"approve", "send-back", "design", "rework", "review-fixes", "review", "resume", "update", "worktree"} {
		if limit, ok := r.limits[verb]; !ok || limit < 5*time.Minute {
			t.Errorf("%s: limit %s (called %v), want minutes", verb, limit, ok)
		}
	}
}
