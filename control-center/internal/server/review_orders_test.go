package server

import (
	"net/http"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestReviewOrdersIncludeAutoPausedWatch(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm order list --json", `{"orders":[{"name":"review-demo","enabled":false,"forge":"github","host":"github.com","repository":"example/widgets","pause_reason":"3 consecutive review failures"}]}`)
	srv, _ := newServer(t, f, pinger{})
	var got apigen.ListReviewOrders200JSONResponse
	if status := getJSON(t, srv.URL+"/api/v1/review-orders", &got); status != 200 || len(got.Orders) != 1 {
		t.Fatalf("status=%d orders=%v", status, got.Orders)
	}
	order := got.Orders[0]
	if order.Enabled || order.PauseReason != "3 consecutive review failures" {
		t.Fatalf("order=%+v", order)
	}
}

func TestReviewOrderOperations(t *testing.T) {
	f := newFake()
	settings := `{"caps":{},"filters":{"skip_drafts":false},"forge":"github","repository":"example/widgets"}`
	for _, action := range []string{"create", "edit"} {
		f.Set("bulletfarm order "+action+" review-demo --settings "+settings, "")
	}
	for _, action := range []string{"enable", "disable", "remove"} {
		f.Set("bulletfarm order "+action+" review-demo", "")
	}
	srv, _ := newServer(t, f, pinger{})
	base := srv.URL + "/api/v1/review-orders/"
	for _, tc := range []struct {
		method, path, body string
		want               int
	}{
		{"POST", "review-demo", settings, 204}, {"PUT", "review-demo", settings, 204},
		{"PUT", "review-demo/enabled", `{"enabled":false}`, 204},
		{"PUT", "review-demo/enabled", `{"enabled":true}`, 204},
		{"PUT", "review-demo/enabled", `{}`, 400}, {"DELETE", "review-demo", "", 204},
		{"DELETE", "--help", "", 400}, {"POST", "review-demo", `{}`, 400},
	} {
		req, err := http.NewRequest(tc.method, base+tc.path, strings.NewReader(tc.body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != tc.want {
			t.Errorf("%s %s: got %d, want %d", tc.method, tc.path, resp.StatusCode, tc.want)
		}
	}
}
