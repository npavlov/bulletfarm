package server

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestVerifyQaOrderEndpoint(t *testing.T) {
	f := newFake()
	preview := `{"order":"qa-demo","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets","rig":"demo","firstCheck":false,` +
		`"message":"Would start AI Manual QA for 1 of the 1 open pull request.","changes":[{"number":7,"title":"Add export","url":"https://example.org/7",` +
		`"headSha":"abc","draft":false,"decision":"start","cause":"ready_after_draft","detail":"Became ready.","sourceRunId":"demo-1"}]}`
	f.Set("bulletfarm qa-order verify qa-demo --json", preview)
	f.Set(`bulletfarm qa-order verify qa-demo --settings {"forge":"github","repository":"example/widgets"} --json`, preview)
	f.SetResponse("bulletfarm qa-order verify qa-missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "qa-order: no QA automation named qa-missing"}})
	f.SetResponse("bulletfarm qa-order verify qa-limited --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "qa-order: bash forge.sh exited 1: rate limited"}})
	srv, _ := newServer(t, f, pinger{})
	base := srv.URL + "/api/v1/qa-orders/"
	for _, tc := range []struct {
		path, body string
		want       int
		message    string
	}{
		{"qa-demo/verify", `{}`, 200, ""},
		{"qa-demo/verify", `{"settings":{"forge":"github","repository":"example/widgets"}}`, 200, ""},
		{"qa-demo/verify", `{"settings":{"forge":"github"}}`, 400, "Choose a forge and repository."},
		{"qa-missing/verify", `{}`, 400, "Could not verify the automation: no QA automation named qa-missing."},
		{"qa-limited/verify", `{}`, 502, "Could not verify the automation: bash forge.sh exited 1: rate limited."},
		{"review-demo/verify", `{}`, 400, ""},
	} {
		resp, err := http.Post(base+tc.path, "application/json", strings.NewReader(tc.body))
		if err != nil {
			t.Fatal(err)
		}
		var body map[string]any
		_ = json.NewDecoder(resp.Body).Decode(&body)
		resp.Body.Close()
		if resp.StatusCode != tc.want {
			t.Errorf("%s %s: got %d, want %d: %v", tc.path, tc.body, resp.StatusCode, tc.want, body)
			continue
		}
		if tc.want == 200 {
			changes, _ := body["changes"].([]any)
			if len(changes) != 1 || changes[0].(map[string]any)["decision"] != "start" {
				t.Errorf("%s %s: %v", tc.path, tc.body, body)
			}
		} else if tc.message != "" && body["message"] != tc.message {
			t.Errorf("%s %s: message %v", tc.path, tc.body, body["message"])
		}
	}
}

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
