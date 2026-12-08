package server

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func send(t *testing.T, method, url, body string) (int, apigen.Error) {
	t.Helper()
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var problem apigen.Error
	_ = json.NewDecoder(resp.Body).Decode(&problem)
	return resp.StatusCode, problem
}

// A refused action answers one sentence, keeps the verb's output in detail,
// and names a run that a failed dispatch left behind.
func TestRefusedActionsKeepMessageAndDetailApart(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm dispatch specs/report --mode manual --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "dispatch: store unavailable\ndispatch: run demo-hwe did not start. Resume with bulletfarm dispatch --resume demo-hwe, or abort it with bulletfarm abort demo-hwe\n"}})
	f.SetResponse("bulletfarm env --host-runtime start demo-fkw --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "bulletfarm: env: the confirmed profile describes no local build; add an [environment] table to it\n"}})
	f.Set("bulletfarm dispatch --resume demo-hwe --json", `{"run_id":"demo-hwe","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":1}`)
	srv, _ := newServer(t, f, pinger{})

	code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/runs", `{"spec":"specs/report"}`)
	if code != http.StatusBadRequest || problem.Error != "dispatch_rejected" || problem.RunId != "demo-hwe" ||
		problem.Message != "Run demo-hwe was recorded but did not start: store unavailable." ||
		!strings.Contains(problem.Detail, "--resume demo-hwe") {
		t.Fatalf("dispatch: %d %+v", code, problem)
	}

	code, problem = send(t, http.MethodPut, srv.URL+"/api/v1/runs/demo-fkw/environment", "")
	if code != http.StatusConflict || problem.Error != "preview_unavailable" ||
		problem.Message != "Could not start the local build: the confirmed profile describes no local build; add an [environment] table to it." {
		t.Fatalf("environment: %d %+v", code, problem)
	}

	code, _ = send(t, http.MethodPost, srv.URL+"/api/v1/runs/demo-hwe/resume", "")
	if code != http.StatusOK {
		t.Fatalf("resume: %d", code)
	}
}
