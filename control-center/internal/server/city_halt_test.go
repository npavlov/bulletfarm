package server

import (
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const stoppedCity = `{"ok":true,"city_path":"/home/dev/cities/demo-city","controller":{"running":false},"running":false,"suspended":false,"rigs":[]}`

// A stopped city answers reads, so every other check can pass: Health,
// and the automation lists, still say that nothing advances and how to
// start it again.
func TestStoppedCityIsReported(t *testing.T) {
	f := newFake()
	f.SetResponse("status --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(stoppedCity)}})
	f.Set("bulletfarm order list --json", `{"orders":[{"name":"review-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets"}]}`)
	f.Set(beadList+"--has-metadata-key bf.order_name", `[]`)
	f.Set("bulletfarm qa-order list --json", `{"orders":[{"name":"qa-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets"}]}`)
	f.Set(beadList+"--type convoy --has-metadata-key bf.qa_order", `[]`)
	srv, _ := newServer(t, f, pinger{})

	var h apigen.Health
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Degraded || !h.City.Ok || h.Halted == nil || h.Halted.HaltedBy != apigen.CityStopped ||
		h.Halted.Resume != "gc start /home/dev/cities/demo-city" {
		t.Fatalf("health %+v halted %+v", h, h.Halted)
	}
	var review apigen.ListReviewOrders200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/review-orders", &review); code != 200 || review.Halted == nil || review.Halted.HaltedBy != apigen.CityStopped {
		t.Fatalf("review automations: %d %+v", code, review)
	}
	var qa apigen.ListQaOrders200JSONResponse
	if code := getJSON(t, srv.URL+"/api/v1/qa-orders", &qa); code != 200 || qa.Halted == nil || !strings.Contains(qa.Halted.Message, "no automation runs") {
		t.Fatalf("QA automations: %d %+v", code, qa)
	}
}

// Health's state reflects the last finished doctor and preflight run: OK
// while every other check passes is not the answer when they did not.
func TestHealthReflectsLastReadiness(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm doctor --json", doctorFail)
	f.Set("bulletfarm preflight --json", preflightNo)
	srv, _ := newServer(t, f, pinger{})
	var h apigen.Health
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Ok || h.Readiness != nil {
		t.Fatalf("before any readiness run: %+v", h)
	}
	postReadiness(t, srv.URL)
	awaitReadiness(t, srv.URL)
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Degraded || h.Readiness == nil || h.Readiness.Ready || h.Readiness.CheckedAt.IsZero() ||
		h.Readiness.Summary != "Doctor: 1 check failed; Preflight: 2 checks failed." {
		t.Fatalf("after a failed run: %+v readiness %+v", h, h.Readiness)
	}

	f.Set("bulletfarm doctor --json", doctorReady)
	f.Set("bulletfarm preflight --json", `{"ready":true,"checks":[{"name":"forge-push","ok":true,"detail":"origin accepts a push"}]}`)
	postReadiness(t, srv.URL)
	awaitReadiness(t, srv.URL)
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Ok || h.Readiness == nil || !h.Readiness.Ready {
		t.Fatalf("after a passed run: %+v readiness %+v", h, h.Readiness)
	}
}
