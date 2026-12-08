package server

import (
	"net/http"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// Forge and worktree failures name their cause instead of "Gas City did not
// complete the request", with the pack's output in detail.
func TestForgeAndWorktreeFailuresNameTheirCause(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm review --order review-widgets --json 404", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "review: bulletfarm: forge: not found: GET repos/example-org/widgets/pulls/404 (Not Found)\n"}})
	f.SetResponse("bulletfarm review --order review-widgets --json 7", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "review: bulletfarm: forge: rate limited: retry after 60 s\n"}})
	f.SetResponse("bulletfarm worktree clean-stale", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "bulletfarm: worktree: the tip of bulletfarm/run-demo-ukj has no recorded remote copy; publish or archive your work before cleanup\n"}})
	srv, _ := newServer(t, f, pinger{})

	code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/reviews/dispatch", `{"order":"review-widgets","change":"404"}`)
	if code != http.StatusBadRequest || problem.Error != "invalid_review" ||
		problem.Message != "Could not start the review: change #404 was not found in example-org/widgets." ||
		!strings.Contains(problem.Detail, "pulls/404 (Not Found)") {
		t.Fatalf("missing change: %d %+v", code, problem)
	}

	code, problem = send(t, http.MethodPost, srv.URL+"/api/v1/reviews/dispatch", `{"order":"review-widgets","change":"7"}`)
	if code != http.StatusBadGateway || problem.Error != "review_failed" ||
		problem.Message != "Could not start the review: rate limited: retry after 60 s." {
		t.Fatalf("forge refusal: %d %+v", code, problem)
	}

	code, problem = send(t, http.MethodDelete, srv.URL+"/api/v1/maintenance/stale-worktrees", "")
	if code != http.StatusConflict || problem.Error != "worktrees_kept" ||
		problem.Message != "Cleanup kept a worktree: the tip of bulletfarm/run-demo-ukj has no recorded remote copy; publish or archive your work before cleanup." ||
		!strings.Contains(problem.Detail, "gc bulletfarm worktree clean-stale: exit status 1") {
		t.Fatalf("cleanup: %d %+v", code, problem)
	}
}
