package server

import (
	"net/http"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestQaOrderOperations(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm qa-order list --json", `{"orders":[{"name":"qa-demo","enabled":false,"forge":"github","host":"github.com","repository":"example/widgets","rig":"demo"}]}`)
	settings := `{"forge":"github","repository":"example/widgets"}`
	for _, action := range []string{"create", "edit"} {
		f.Set("bulletfarm qa-order "+action+" qa-demo --settings "+settings, "")
	}
	for _, action := range []string{"enable", "disable", "remove"} {
		f.Set("bulletfarm qa-order "+action+" qa-demo", "")
	}
	srv, _ := newServer(t, f, pinger{})
	var got apigen.ListQaOrders200JSONResponse
	if status := getJSON(t, srv.URL+"/api/v1/qa-orders", &got); status != 200 || len(got.Orders) != 1 || got.Orders[0].Rig != "demo" {
		t.Fatalf("status=%d orders=%v", status, got.Orders)
	}
	base := srv.URL + "/api/v1/qa-orders/"
	for _, tc := range []struct {
		method, path, body string
		want               int
	}{
		{"POST", "qa-demo", settings, 204}, {"PUT", "qa-demo", settings, 204},
		{"PUT", "qa-demo/enabled", `{"enabled":false}`, 204},
		{"PUT", "qa-demo/enabled", `{"enabled":true}`, 204},
		{"PUT", "qa-demo/enabled", `{}`, 400}, {"DELETE", "qa-demo", "", 204},
		{"DELETE", "--help", "", 400}, {"POST", "qa-demo", `{}`, 400},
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
