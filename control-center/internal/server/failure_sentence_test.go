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

// A review by URL says in the panel's and MCP's words why it cannot start: an
// issue or other non-change URL is refused before gc runs, and the verb's
// "no order watches" refusal names the automation instead.
func TestReviewByURLRefusalsSayAutomation(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm review --json https://github.com/other-org/thing/pull/3", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2,
		Stderr: "review: no order watches this repository\n"}})
	f.Set("bulletfarm review --order review-widgets --json 12", `{"order":"review-widgets","status":"started","changes":[]}`)
	srv, _ := newServer(t, f, pinger{})

	code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/reviews/dispatch", `{"change":"https://github.com/other-org/thing/pull/3"}`)
	if code != http.StatusBadRequest || problem.Error != "invalid_review" ||
		!strings.HasPrefix(problem.Message, "Could not start the review: no Code Review automation watches this repository") ||
		strings.Contains(problem.Message, "order") || !strings.Contains(problem.Detail, "no order watches this repository") {
		t.Fatalf("unwatched: %d %+v", code, problem)
	}
	for _, tc := range []struct{ change, message string }{
		{"https://github.com/example-org/widgets/issues/7", "The URL names an issue, not a pull or merge request"},
		{"https://gitlab.example.org/group/app/-/issues/7", "The URL names an issue, not a pull or merge request"},
		{"https://github.com/example-org/widgets", "The URL is not a pull or merge request"},
		{"ftp://github.com/example-org/widgets/pull/3", "Enter a change number, or paste"},
	} {
		code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/reviews/dispatch", `{"change":"`+tc.change+`"}`)
		if code != http.StatusBadRequest || !strings.HasPrefix(problem.Message, tc.message) {
			t.Errorf("%s: %d %+v", tc.change, code, problem)
		}
	}
	for _, call := range f.Calls() {
		if strings.Contains(call, "issues") || strings.Contains(call, "ftp:") {
			t.Fatalf("refused change reached gc: %s", call)
		}
	}
	// "#12", as the panel accepts it, is change 12.
	if code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/reviews/dispatch", `{"order":"review-widgets","change":"#12"}`); code != http.StatusOK {
		t.Fatalf("#12: %d %+v", code, problem)
	}
}
