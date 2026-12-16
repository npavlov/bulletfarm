package server

import (
	"context"
	"encoding/json"
	"net/http"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

const beadList = "bd list --all --include-ephemeral --include-gates --limit 0 --json "

func TestAutomationListsCarryLastActivity(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm order list --json", `{"orders":[
		{"name":"review-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets",
		 "lastCheck":{"startedAt":"2026-12-01T11:00:00.000Z","finishedAt":"2026-12-01T11:00:02.000Z","trigger":"interval","result":"nothing","message":"No eligible changes to review.","startedRuns":0}},
		{"name":"review-quiet","enabled":false,"forge":"github","host":"github.com","repository":"example/quiet"}]}`)
	f.Set(beadList+"--has-metadata-key bf.order_name", `[
		{"id":"rv-1","status":"closed","created_at":"2026-12-01T10:00:00Z","closed_at":"2026-12-01T10:30:00Z","metadata":{"bf.order_name":"review-widgets","bf.review_outcome":"fail"}}]`)
	f.Set("bulletfarm qa-order list --json", `{"orders":[{"name":"qa-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets",
		"lastCheck":{"startedAt":"2026-12-01T11:00:00.000Z","trigger":"run_now","result":"interrupted","message":"The check was stopped before it finished.","startedRuns":0}}]}`)
	f.SetResponse(beadList+"--type convoy --has-metadata-key bf.qa_order", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "store offline"}})
	srv, _ := newServer(t, f, pinger{})

	var review apigen.ListReviewOrders200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/review-orders", &review); code != 200 || len(review.Orders) != 2 || review.ActivityUnavailable != "" {
		t.Fatalf("review list: %d %+v", code, review)
	}
	widgets, quiet := review.Orders[0], review.Orders[1]
	if widgets.LastActivityAt == nil || !widgets.LastActivityAt.Equal(time.Date(2026, 12, 1, 10, 30, 0, 0, time.UTC)) ||
		widgets.LastOutcome != apigen.AutomationOutcomeFailed || widgets.LastRunId != "rv-1" {
		t.Fatalf("last activity: %+v", widgets)
	}
	if quiet.LastActivityAt != nil || quiet.LastOutcome != "" || quiet.LastRunId != "" {
		t.Fatalf("an automation without runs has no activity: %+v", quiet)
	}
	// A check that started nothing is told apart from no check at all.
	if c := widgets.LastCheck; c == nil || c.Result != apigen.CheckNothing || c.Trigger != apigen.CheckByInterval || c.FinishedAt == nil || c.Message == "" {
		t.Fatalf("last check: %+v", widgets.LastCheck)
	}
	if quiet.LastCheck != nil {
		t.Fatalf("no recorded check: %+v", quiet.LastCheck)
	}
	// The paused banner does not pay for the bead read.
	calls := len(f.Calls())
	f.Set("bulletfarm order list --json --paused-only", `{"orders":[]}`)
	if code := getJSON(t, srv.URL+"/api/v1/review-orders?pausedOnly=true", &review); code != 200 || len(f.Calls()) != calls+1 {
		t.Fatalf("paused-only list read activity: %d %v", code, f.Calls()[calls:])
	}

	var qa apigen.ListQaOrders200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders", &qa); code != 200 || len(qa.Orders) != 1 || qa.ActivityUnavailable == "" || qa.Orders[0].LastActivityAt != nil {
		t.Fatalf("unreadable activity still lists the automations: %d %+v", code, qa)
	}
	// The last check comes with the order, so unreadable beads do not hide it.
	if c := qa.Orders[0].LastCheck; c == nil || c.Result != apigen.CheckInterrupted || c.Trigger != apigen.CheckByRunNow || c.FinishedAt != nil {
		t.Fatalf("interrupted check: %+v", qa.Orders[0].LastCheck)
	}
}

func TestSweepAutomationsNow(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm review-sweep review-widgets --json", `{"order":"review-widgets","status":"started","message":"Started 1 review.","runs":[{"number":7,"runId":"rv-9"}]}`)
	f.Set("bulletfarm qa-sweep qa-widgets --json", `{"order":"qa-widgets","status":"busy","message":"Another sweep of this automation is running.","runs":[]}`)
	f.SetResponse("bulletfarm review-sweep review-gone --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "review-sweep: No such file or directory"}})
	f.SetResponse("bulletfarm qa-sweep qa-broken --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "qa-sweep: QA #8: forge unreachable"}})
	srv, _ := newServer(t, f, pinger{})
	post := func(path string, dst any) int {
		t.Helper()
		resp, err := http.Post(srv.URL+path, "application/json", nil)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		if err := json.NewDecoder(resp.Body).Decode(dst); err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		return resp.StatusCode
	}
	var result apigen.OrderSweepResult
	if code := post("/api/v1/review-orders/review-widgets/sweep", &result); code != 200 || result.Status != "started" || result.Runs[0].RunId != "rv-9" {
		t.Fatalf("review sweep: %d %+v", code, result)
	}
	if code := post("/api/v1/qa-orders/qa-widgets/sweep", &result); code != 200 || result.Status != "busy" {
		t.Fatalf("QA sweep: %d %+v", code, result)
	}
	var problem apigen.Error
	if code := post("/api/v1/review-orders/review-gone/sweep", &problem); code != 400 || problem.Error != "invalid_order" {
		t.Fatalf("missing automation: %d %+v", code, problem)
	}
	if code := post("/api/v1/qa-orders/qa-broken/sweep", &problem); code != 502 || problem.Detail == "" {
		t.Fatalf("failed sweep keeps gc's detail: %d %+v", code, problem)
	}
}

func TestQaOrderRuns(t *testing.T) {
	f := newFake()
	f.Set(beadList+"--type convoy --has-metadata-key bf.qa_order", `[
		{"id":"qa-a","status":"closed","created_at":"2026-12-01T10:00:00Z","closed_at":"2026-12-01T11:00:00Z","metadata":{"bf.qa_order":"qa-widgets","bf.qa_state":"done"}},
		{"id":"qa-b","status":"open","created_at":"2026-12-02T10:00:00Z","metadata":{"bf.qa_order":"qa-widgets","bf.qa_state":"running"}},
		{"id":"qa-c","status":"open","created_at":"2026-12-02T10:00:00Z","metadata":{"bf.qa_order":"qa-other","bf.qa_state":"running"}}]`)
	f.Set("bulletfarm qa-order list --json", `{"orders":[{"name":"qa-none"},{"name":"qa-widgets"}]}`)
	srv, _ := newServer(t, f, pinger{})
	var got apigen.ListQaOrderRuns200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-widgets/runs", &got); code != 200 || len(got.Runs) != 2 || got.Runs[0].Id != "qa-b" {
		t.Fatalf("runs: %d %+v", code, got)
	}
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-widgets/runs?limit=1", &got); code != 200 || len(got.Runs) != 1 {
		t.Fatalf("limit: %d %+v", code, got)
	}
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-none/runs", &got); code != 200 || got.Runs == nil || len(got.Runs) != 0 {
		t.Fatalf("no runs is an empty list: %d %+v", code, got)
	}
	var problem apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-nope/runs", &problem); code != 404 || problem.Error != "not_found" || problem.Message != "No automation named qa-nope." {
		t.Fatalf("an unknown automation is not found: %d %+v", code, problem)
	}
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-other/runs", &got); code != 200 || len(got.Runs) != 1 {
		t.Fatalf("a removed automation keeps its runs: %d %+v", code, got)
	}
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders/qa-widgets/runs?limit=0", &problem); code != 400 {
		t.Fatalf("bad limit: %d", code)
	}
}

func TestReviewHistoryByAutomationAndUsageRange(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if _, err := st.DB.Exec(`INSERT INTO reviews(id,order_name,forge,repository,change_number,verdict,reviewed_at) VALUES
		('a','review-widgets','github','example/widgets',1,'pass','2026-12-01T00:00:00Z'),
		('b','review-other','github','example/other',2,'pass','2026-12-02T00:00:00Z'),
		('c','review-widgets','github','example/widgets',3,'fail','2026-12-03T00:00:00Z');
		INSERT INTO token_usage(session_id,source_ref,run_id,input_tokens,occurred_at) VALUES
		('s','1','r',1,'2026-11-30T23:59:59Z'),('s','2','r',2,'2026-12-01T00:00:00Z'),('s','3','r',4,'2026-12-02'),('s','4','r',8,'2026-12-03T12:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	srv, _ := newServer(t, newFake(), st)
	var page apigen.ListReviewHistory200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/review-history?order=review-widgets", &page); code != 200 || len(page.Reviews) != 2 ||
		page.Reviews[0].Id != "c" || page.Reviews[1].Id != "a" {
		t.Fatalf("history by automation: %d %+v", code, page)
	}
	var problem apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/review-history?order=--all", &problem); code != 400 {
		t.Fatalf("bad automation name: %d", code)
	}
	var groups []apigen.UsageGroup
	for _, tc := range []struct {
		query  string
		tokens int64
	}{{"", 15}, {"&from=2026-12-01", 14}, {"&to=2026-12-02", 7}, {"&from=2026-12-01&to=2026-12-02", 6}, {"&from=2026-12-03&to=2026-12-03", 8}} {
		if code := getJSON(t, srv.URL+"/api/v1/usage?group=run"+tc.query, &groups); code != 200 || len(groups) != 1 || groups[0].Tokens != tc.tokens {
			t.Errorf("usage%s: %d %+v", tc.query, code, groups)
		}
	}
	for _, q := range []string{"&from=12/01/2026", "&from=2026-12-03&to=2026-12-01", "&to=2026-02-30"} {
		if code := getJSON(t, srv.URL+"/api/v1/usage?group=day"+q, &problem); code != 400 {
			t.Errorf("usage%s: %d", q, code)
		}
	}
}
