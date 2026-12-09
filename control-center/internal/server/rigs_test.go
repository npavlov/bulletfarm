package server

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// rigListing is `gc bulletfarm rig list --json` for a city with its HQ store
// and one project rig (gc 1.5.1's shape).
const rigListing = `{"_cache_age_s":0,"city_name":"demo-city","city_path":"/tmp/demo-city","ok":true,"rigs":[` +
	`{"name":"demo-city","path":"/tmp/demo-city","prefix":"hq","hq":true,"suspended":false,"running":true,"beads":"initialized"},` +
	`{"name":"app","path":"/tmp/app","prefix":"app","default_branch":"main","hq":false,"suspended":false,"running":false,"beads":"initialized"}],` +
	`"schema_version":"1","summary":{"total":2,"suspended":0,"running":1}}`

func newRigServer(t *testing.T, f *gcexec.Fake, served string, selection apigen.ServiceContextRigSelection, city string) *httptest.Server {
	t.Helper()
	b := events.NewBroker(0)
	srv := httptest.NewServer(Handler(Options{
		Source: &livestate.Client{Runner: f, Rig: served}, Store: pinger{}, Broker: b,
		Network: config.Config{CityDir: city},
		Rig:     RigContext{Name: served, Selection: selection},
	}))
	t.Cleanup(func() { b.Close(); srv.Close() })
	return srv
}

func TestServiceContext(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm rig list --json", rigListing)
	srv := newRigServer(t, f, "app", apigen.RigSelectionSole, "/tmp/demo-city")
	var got apigen.ServiceContext
	if code := getJSON(t, srv.URL+"/api/v1/context", &got); code != 200 {
		t.Fatalf("code %d", code)
	}
	if got.CityName != "demo-city" || got.CityPath != "/tmp/demo-city" || got.Rig != "app" || got.RigSelection != apigen.RigSelectionSole {
		t.Fatalf("context %+v", got)
	}
	if !strings.Contains(got.ChangeRig, "bulletfarm-cc service install -city /tmp/demo-city -rig NAME") {
		t.Fatalf("change rig %q", got.ChangeRig)
	}
	// The name is read once: a later gc failure does not change it.
	f.SetResponse("bulletfarm rig list --json", gcexec.Response{Err: errors.New("gc: not found")})
	getJSON(t, srv.URL+"/api/v1/context", &got)
	if got.CityName != "demo-city" {
		t.Fatalf("cached city name %q", got.CityName)
	}
}

// Without gc the shell still names the city, from its directory; a service
// started without a rig says so.
func TestServiceContextWithoutGC(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm rig list --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "gc: controller unreachable"}})
	srv := newRigServer(t, f, "", "", "/tmp/my cities/north")
	var got apigen.ServiceContext
	getJSON(t, srv.URL+"/api/v1/context", &got)
	if got.CityName != "north" || got.Rig != "" || got.RigSelection != apigen.RigSelectionNone {
		t.Fatalf("context %+v", got)
	}
	if !strings.Contains(got.ChangeRig, "-city '/tmp/my cities/north' -rig NAME") {
		t.Fatalf("change rig quotes the city: %q", got.ChangeRig)
	}
}

// The city is named as Gas City names it, from site.toml or city.toml, not by
// its directory, and without waiting for gc (bf-3qx.1.45).
func TestServiceContextNamesCityFromConfig(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm rig list --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "gc: controller unreachable"}})
	city := filepath.Join(t.TempDir(), "city")
	if err := os.MkdirAll(filepath.Join(city, ".gc"), 0o755); err != nil {
		t.Fatal(err)
	}
	write := func(name, text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(city, name), []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("city.toml", "include = [\"providers.toml\"]\n\n[workspace]\nprovider = \"claude\"\nname = 'harbor' # shared\n")
	srv := newRigServer(t, f, "app", apigen.RigSelectionSole, city)
	var got apigen.ServiceContext
	getJSON(t, srv.URL+"/api/v1/context", &got)
	if got.CityName != "harbor" {
		t.Fatalf("city.toml name: %q", got.CityName)
	}
	write(".gc/site.toml", "workspace_name = \"north \\\"yard\\\"\"\nworkspace_prefix = \"hq\"\n\n[[rig]]\nname = \"app\"\n")
	getJSON(t, srv.URL+"/api/v1/context", &got)
	if got.CityName != `north "yard"` {
		t.Fatalf("site.toml name: %q", got.CityName)
	}
	for _, call := range f.Calls() {
		t.Fatalf("gc was asked for the name: %s", call)
	}
}

func TestListRigs(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm rig list --json", rigListing)
	srv := newRigServer(t, f, "app", apigen.RigSelectionConfigured, "/tmp/demo-city")
	var got apigen.RigList
	if code := getJSON(t, srv.URL+"/api/v1/rigs", &got); code != 200 {
		t.Fatalf("code %d", code)
	}
	want := apigen.Rig{Name: "app", Path: "/tmp/app", Prefix: "app", DefaultBranch: "main", Served: true}
	if got.CityName != "demo-city" || len(got.Rigs) != 1 || got.Rigs[0] != want {
		t.Fatalf("rigs %+v", got)
	}

	f.SetResponse("bulletfarm rig list --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "gc: controller unreachable"}})
	var problem apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/rigs", &problem); code != http.StatusBadGateway || problem.Error != "gc_unavailable" {
		t.Fatalf("unreadable: %d %+v", code, problem)
	}
}

func TestAddRig(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm rig add --rig-path=~/src/widgets --yes", "Rig:            widgets (/home/example/src/widgets)\n")
	full := "bulletfarm rig add --rig-path=/srv/widgets --name=widgets --default-branch=trunk --worktree-base=/srv/wt " +
		"--forge=gitlab --host=git.example.org --repo=example/widgets --mode=automatic --yes"
	f.Set(full, "ok\n")
	f.SetResponse("bulletfarm rig add --rig-path=/srv/private --yes", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stdout: []byte("Rig:            private (/srv/private)\n"),
		Stderr: "bulletfarm: cannot read github repository example/private on github.com\n"}})
	f.SetResponse("bulletfarm rig add --rig-path=/srv/broken --yes", gcexec.Response{Err: errors.New("gc: not found")})
	srv := newRigServer(t, f, "app", apigen.RigSelectionConfigured, "/tmp/demo-city")

	code, _ := send(t, http.MethodPost, srv.URL+"/api/v1/rigs", `{"path":"~/src/widgets"}`)
	if code != http.StatusCreated {
		t.Fatalf("defaults: %d", code)
	}
	code, _ = send(t, http.MethodPost, srv.URL+"/api/v1/rigs", `{"path":"/srv/widgets","name":"widgets","defaultBranch":"trunk",
		"worktreeBase":"/srv/wt","forge":"gitlab","host":"git.example.org","repository":"example/widgets","runMode":"automatic"}`)
	if code != http.StatusCreated {
		t.Fatalf("every setting: %d", code)
	}
	for _, tc := range []struct{ body, message string }{
		{`{"path":"relative/dir"}`, "Enter an absolute repository directory, or one under ~/."},
		{`{"path":"/srv/x","name":"--help"}`, "A rig name uses letters"},
		{`{"path":"/srv/x","defaultBranch":"main\nother"}`, "The default branch holds a line break."},
		{`{"path":""}`, ""},
	} {
		code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/rigs", tc.body)
		if code != http.StatusBadRequest || !strings.HasPrefix(problem.Message, tc.message) {
			t.Errorf("%s: %d %+v", tc.body, code, problem)
		}
	}
	code, problem := send(t, http.MethodPost, srv.URL+"/api/v1/rigs", `{"path":"/srv/private"}`)
	if code != http.StatusBadRequest || problem.Message != "Could not add the rig: cannot read github repository example/private on github.com." ||
		!strings.Contains(problem.Detail, "Rig:            private") {
		t.Fatalf("refused setup: %d %+v", code, problem)
	}
	if code, _ = send(t, http.MethodPost, srv.URL+"/api/v1/rigs", `{"path":"/srv/broken"}`); code != http.StatusBadGateway {
		t.Fatalf("gc failure: %d", code)
	}
	for _, call := range f.Calls() {
		if strings.Contains(call, "relative/dir") || strings.Contains(call, "--help") {
			t.Fatalf("refused input reached gc: %s", call)
		}
	}
}

func TestRemoveRig(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm rig list --json", rigListing)
	f.Set("bulletfarm rig remove app", "")
	srv := newRigServer(t, f, "app", apigen.RigSelectionConfigured, "/tmp/demo-city")
	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/api/v1/rigs/app", nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("remove: %d", resp.StatusCode)
	}
	// The HQ store and unknown names are refused before the verb runs.
	for _, name := range []string{"demo-city", "nope"} {
		if code, problem := send(t, http.MethodDelete, srv.URL+"/api/v1/rigs/"+name, ""); code != http.StatusNotFound || problem.Error != "not_found" {
			t.Fatalf("remove %s: %d %+v", name, code, problem)
		}
	}
	if code, _ := send(t, http.MethodDelete, srv.URL+"/api/v1/rigs/-x", ""); code != http.StatusBadRequest {
		t.Fatalf("bad name: %d", code)
	}
	f.SetResponse("bulletfarm rig remove app", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "bulletfarm: another setup holds /tmp/demo-city/.bulletfarm-init.lock\n"}})
	if code, problem := send(t, http.MethodDelete, srv.URL+"/api/v1/rigs/app", ""); code != http.StatusBadRequest ||
		problem.Message != "Could not remove the rig: another setup holds /tmp/demo-city/.bulletfarm-init.lock." {
		t.Fatalf("refused remove: %d %+v", code, problem)
	}
	for _, call := range f.Calls() {
		if call == "bulletfarm rig remove demo-city" || call == "bulletfarm rig remove nope" {
			t.Fatalf("refused remove reached gc: %s", call)
		}
	}
}
