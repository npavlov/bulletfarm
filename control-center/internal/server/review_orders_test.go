package server

import (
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
