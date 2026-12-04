package server

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestReviewHistoryFromImportedBeads(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, filepath.Join(t.TempDir(), "history.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	f := newFake()
	f.Set("bd list --json --limit 0 --type convoy --all", "[]")
	f.Set("bd list --json --limit 0 --status closed", `[
		{"id":"new","status":"closed","closed_at":"2026-01-02T00:00:01Z","metadata":{"bf.order_name":"review-widget","bf.forge":"gitlab","bf.host":"code.example.net","bf.repository":"example/sub/widget","bf.change_number":7,"bf.verdict":"changes","bf.findings_count":2,"bf.posted":true,"bf.review_lanes":["correctness","tests"],"bf.workflow_id":"wf"}},
		{"id":"old","status":"closed","closed_at":"2026-01-02T00:00:00Z","metadata":{"bf.order_name":"review-other","bf.forge":"github","bf.repository":"example/other","bf.change_number":9,"bf.verdict":"pass"}},
		{"id":"wf","status":"closed","metadata":{"gc.kind":"workflow","gc.input_convoy_id":"convoy","gc.outcome":"pass"}}
	]`)
	if err := st.ImportHistory(ctx, f, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := st.DB.Exec(`INSERT INTO token_usage(session_id,source_ref,run_id,occurred_at,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cost_microusd)
		VALUES ('s','a','convoy','2026-01-02',1,2,3,4,15),('s','b','convoy','2026-01-02',5,6,7,8,20),
		('s','other','','2026-01-02',100,100,100,100,20)`); err != nil {
		t.Fatal(err)
	}
	srv, _ := newServer(t, f, st)
	var first, second apigen.ListReviewHistory200JSONResponse
	base := srv.URL + "/api/v1/review-history"
	if code := getJSON(t, base+"?limit=1", &first); code != 200 || len(first.Reviews) != 1 || !first.HasMore {
		t.Fatalf("first page: %d %+v", code, first)
	}
	r := first.Reviews[0]
	if r.Id != "new" || r.Url != "https://code.example.net/example/sub/widget/-/merge_requests/7" || r.Tokens == nil || *r.Tokens != 36 || r.CostMicrousd == nil || *r.CostMicrousd != 35 || len(r.Lanes) != 2 || !r.Posted || r.FindingsCount != 2 {
		t.Fatalf("first review: %+v", r)
	}
	if code := getJSON(t, base+"?limit=1&offset=1", &second); code != 200 || len(second.Reviews) != 1 || second.HasMore {
		t.Fatalf("second page: %d %+v", code, second)
	}
	r = second.Reviews[0]
	if r.Id != "old" || r.Url != "https://github.com/example/other/pull/9" || r.Tokens != nil || r.CostMicrousd != nil || r.Lanes == nil || r.Posted {
		t.Fatalf("older review: %+v", r)
	}
	if _, err := st.DB.Exec(`UPDATE token_usage SET cost_microusd=0 WHERE source_ref='b'`); err != nil {
		t.Fatal(err)
	}
	var changed apigen.ListReviewHistory200JSONResponse
	if code := getJSON(t, base, &changed); code != 200 || len(changed.Reviews) != 2 || changed.Reviews[0].CostMicrousd != nil {
		t.Fatalf("unpriced review: %d %+v", code, changed)
	}
	for _, q := range []string{"?limit=0", "?limit=101", "?offset=-1"} {
		var e apigen.Error
		if code := getJSON(t, base+q, &e); code != 400 {
			t.Errorf("invalid page %s: status %d", q, code)
		}
	}
}
