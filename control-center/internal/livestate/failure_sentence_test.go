package livestate

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// A forge failure during a review is a specific sentence, not "Gas City did
// not complete the request"; the forge's own line stays in the detail.
func TestDispatchReviewNamesTheForgeFailure(t *testing.T) {
	const cmd = "bulletfarm review --order review-widgets --json 404"
	f := gcexec.NewFake()
	c := &Client{Runner: f}
	ctx := context.Background()
	in := apigen.ReviewDispatchRequest{Order: "review-widgets", Change: "404"}

	f.SetResponse(cmd, fail(1, "bulletfarm: forge: not found: GET repos/example-org/widgets/pulls/404 (Not Found)\n"+
		"review: forge: not found: GET repos/example-org/widgets/pulls/404 (Not Found)\n"))
	_, err := c.DispatchReview(ctx, in)
	var action *ActionError
	if !errors.Is(err, ErrReviewTarget) || !errors.As(err, &action) {
		t.Fatalf("missing change: %v", err)
	}
	if action.Message != "Could not start the review: change #404 was not found in example-org/widgets." {
		t.Fatalf("message %q", action.Message)
	}
	if !strings.Contains(action.Detail, "pulls/404 (Not Found)") || !strings.HasPrefix(action.Detail, "gc bulletfarm review: exit status 1") {
		t.Fatalf("detail %q", action.Detail)
	}

	f.SetResponse(cmd, fail(1, "review: bulletfarm: forge: not found: GET projects/example-group%2Fwidgets/merge_requests/9 (404 Not Found)\n"))
	if _, err = c.DispatchReview(ctx, in); !errors.As(err, &action) || action.Message != "Could not start the review: change #9 was not found in example-group/widgets." {
		t.Fatalf("GitLab change: %v", err)
	}

	f.SetResponse(cmd, fail(1, "review: bulletfarm: forge: authentication failed: run gh auth login\n"))
	_, err = c.DispatchReview(ctx, in)
	if !errors.Is(err, ErrReviewFailed) || errors.Is(err, ErrReviewTarget) || !errors.As(err, &action) {
		t.Fatalf("forge refusal: %v", err)
	}
	if action.Message != "Could not start the review: authentication failed: run gh auth login." {
		t.Fatalf("message %q", action.Message)
	}

	// gc itself failing stays an upstream failure.
	f.SetResponse(cmd, fail(1, "gc: city is not running\n"))
	var up *UpstreamError
	if _, err = c.DispatchReview(ctx, in); errors.As(err, &action) || !errors.As(err, &up) {
		t.Fatalf("gc failure: %v", err)
	}
}

func TestCleanStaleWorktreesSaysWhyAWorktreeWasKept(t *testing.T) {
	const cmd = "bulletfarm worktree clean-stale"
	f := gcexec.NewFake()
	c := &Client{Runner: f}
	ctx := context.Background()

	f.SetResponse(cmd, fail(1, "bulletfarm: worktree: the tip of bulletfarm/run-demo-ukj has no recorded remote copy; publish or archive your work before cleanup\n"))
	err := c.CleanStaleWorktrees(ctx)
	var action *ActionError
	if !errors.Is(err, ErrWorktreesKept) || !errors.As(err, &action) {
		t.Fatalf("kept: %v", err)
	}
	if action.Message != "Cleanup kept a worktree: the tip of bulletfarm/run-demo-ukj has no recorded remote copy; publish or archive your work before cleanup." {
		t.Fatalf("message %q", action.Message)
	}
	if !strings.Contains(action.Detail, "bulletfarm: worktree: the tip of bulletfarm/run-demo-ukj") {
		t.Fatalf("detail %q", action.Detail)
	}

	f.SetResponse(cmd, gcexec.Response{Stdout: []byte("Removed /srv/wt/demo-a/units/api\n"), Err: &gcexec.ExitError{ExitCode: 1, Stderr: "bulletfarm: forge: rate limited: retry after 60 s\n" +
		"bulletfarm: worktree: local files remain at /srv/wt/demo-a/run; archive or commit them and retry\n" +
		"bulletfarm: worktree: the tip of bulletfarm/run-demo-b has no recorded remote copy; publish or archive your work before cleanup\n"}})
	if err = c.CleanStaleWorktrees(ctx); !errors.As(err, &action) ||
		action.Message != "Cleanup kept 2 worktrees; the first was kept because local files remain at /srv/wt/demo-a/run; archive or commit them and retry." {
		t.Fatalf("two kept: %v", err)
	}

	f.SetResponse(cmd, fail(2, "bulletfarm: cannot resolve the rig\n"))
	var up *UpstreamError
	if err = c.CleanStaleWorktrees(ctx); errors.As(err, &action) || !errors.As(err, &up) {
		t.Fatalf("usage failure: %v", err)
	}
}
