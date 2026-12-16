package server

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

const (
	convoyList   = `{"schema_version":"1","ok":true,"convoys":[{"id":"bf-run-1","title":"Add a health page","status":"open","progress":{"closed":1,"total":3},"owned":true}],"summary":{"total":1}}`
	convoyStatus = `{"schema_version":"1","ok":true,"convoy":{"id":"bf-run-1","title":"Add a health page","status":"open","owned":true},"progress":{"closed":1,"total":2},"children":[{"id":"bf-s1","title":"Plan","status":"closed","type":"task"},{"id":"bf-s2","title":"Build","status":"open","type":"task"}]}`
	orderList    = `{"ok":true,"orders":[{"name":"review-app","scoped_name":"review-app","type":"formula","formula":"review","trigger":"cooldown","interval":"5m","enabled":true}],"summary":{"count":1},"schema_version":"1"}`
	failure      = `{"schema_version":"1","ok":false,"error":{"code":"command_failed","message":"command failed; see stderr for diagnostics","exit_code":1}}`
)

type pinger struct{ err error }

func (p pinger) Ping(context.Context) error { return p.err }

func (p pinger) StorageHealth(context.Context, string, string) apigen.StorageHealth {
	return apigen.StorageHealth{
		Status:    apigen.StorageOK,
		CheckedAt: time.Now().UTC(),
		Database: apigen.DatabaseStorage{
			Status: apigen.StorageOK, ObjectsStatus: apigen.ObjectsOK,
			Objects: []apigen.DatabaseObject{}, Growth: apigen.StorageGrowth{},
		},
		Artifacts:   apigen.ArtifactStorage{Status: apigen.StorageOK, Groups: []apigen.ArtifactGroup{}},
		Maintenance: apigen.MaintenanceState{},
	}
}

func newFake() *gcexec.Fake {
	f := gcexec.NewFake()
	f.Set("version --json", `{"ok":true,"schema_version":"1","version":"1.5.1"}`)
	f.Set("bd list --limit 1 --json", `[]`)
	f.Set("convoy list --json", convoyList)
	f.Set("convoy status bf-run-1 --json", convoyStatus)
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id bf-run-1", "[]")
	f.SetResponse("convoy status bf-missing --json", gcexec.Response{
		Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(failure), Stderr: "bead bf-missing not found"},
	})
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id bf-missing", "[]")
	f.Set("order list --json", orderList)
	f.Set("bulletfarm changes bf-run-1 --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[{"path":"main.go","oldPath":"","status":"modified","binary":false}]}`)
	f.Set("bulletfarm changes bf-run-1 --path main.go --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[],"selected":{"path":"main.go","oldPath":"","status":"modified","binary":false,"patch":"+new"}}`)
	f.Set("bulletfarm changes bf-run-1 --path main.go --context all --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[],"selected":{"path":"main.go","oldPath":"","status":"modified","binary":false,"scope":"committed","patch":"+all"}}`)
	f.SetResponse("bulletfarm changes bf-missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: run bf-missing not found"}})
	f.SetResponse("bulletfarm changes bf-run-1 --path nope --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: path is not changed in run bf-run-1: nope"}})
	return f
}

func newServer(t *testing.T, f *gcexec.Fake, store Pinger) (*httptest.Server, *events.Broker) {
	t.Helper()
	b := events.NewBroker(0)
	h := Handler(Options{
		Source: &livestate.Client{Runner: f},
		Store:  store,
		Broker: b,
		UI: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_, _ = io.WriteString(w, "ui")
		}),
	})
	srv := httptest.NewServer(h)
	t.Cleanup(func() { b.Close(); srv.Close() })
	return srv, b
}

func getJSON(t *testing.T, url string, dst any) int {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if ct := resp.Header.Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
		t.Fatalf("%s: content type %q", url, ct)
	}
	if err := json.NewDecoder(resp.Body).Decode(dst); err != nil {
		t.Fatalf("%s: %v", url, err)
	}
	return resp.StatusCode
}

func TestHealth(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var h apigen.Health
	if code := getJSON(t, srv.URL+"/api/v1/health", &h); code != 200 {
		t.Fatalf("code %d", code)
	}
	if h.Status != apigen.Ok || !h.Gc.Ok || h.Gc.Version != "1.5.1" || !h.City.Ok || !h.Store.Ok || h.Version == "" {
		t.Fatalf("health %+v", h)
	}
}

// gc can answer its version while every read of the city fails (its
// controller is down): Health must say so, not report OK.
func TestHealthCityUnreadable(t *testing.T) {
	f := newFake()
	f.SetResponse("bd list --limit 1 --json", gcexec.Response{Err: &gcexec.ExitError{
		Args: []string{"bd", "list", "--limit", "1", "--json"}, ExitCode: 1,
		Stderr: "gc: controller unreachable: connection refused"}})
	srv, _ := newServer(t, f, pinger{})
	var h apigen.Health
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Degraded || h.City.Ok || !h.Gc.Ok {
		t.Fatalf("health %+v", h)
	}
	if !strings.HasPrefix(h.City.Detail, "Gas City could not be read: ") || !strings.Contains(h.City.Detail, "controller unreachable") {
		t.Fatalf("city detail %q", h.City.Detail)
	}

	f.SetResponse("version --json", gcexec.Response{Err: errors.New("gc: not found")})
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.City.Ok || !strings.Contains(h.City.Detail, "Not checked") {
		t.Fatalf("city without gc %+v", h.City)
	}
}

func TestHealthDegraded(t *testing.T) {
	f := newFake()
	f.Set("version --json", `{"ok":true,"version":"1.5.0"}`)
	srv, _ := newServer(t, f, pinger{err: errors.New("disk gone")})
	var h apigen.Health
	getJSON(t, srv.URL+"/api/v1/health", &h)
	if h.Status != apigen.Degraded || h.Gc.Ok || h.Store.Ok || !strings.Contains(h.Gc.Detail, "older") {
		t.Fatalf("health %+v", h)
	}
}

func TestListRuns(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var l apigen.RunList
	if code := getJSON(t, srv.URL+"/api/v1/runs", &l); code != 200 {
		t.Fatalf("code %d", code)
	}
	if len(l.Runs) != 1 || l.Runs[0].Id != "bf-run-1" || l.Runs[0].Progress.Total != 3 {
		t.Fatalf("runs %+v", l)
	}
}

func TestGetRun(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var d apigen.RunDetail
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1", &d); code != 200 {
		t.Fatalf("code %d", code)
	}
	if d.Run.Id != "bf-run-1" || len(d.Units) != 2 || d.Units[1].Status != "open" {
		t.Fatalf("detail %+v", d)
	}
	var e apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-missing", &e); code != 404 || e.Error != "not_found" {
		t.Fatalf("missing: %d %+v", code, e)
	}
}

func TestGetRunChanges(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var changes apigen.RunChanges
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1/changes", &changes); code != 200 || len(changes.Files) != 1 || changes.Files[0].Path != "main.go" {
		t.Fatalf("changes: %d %+v", code, changes)
	}
	if changes.Selected != nil {
		t.Fatalf("list read carries a selected file: %+v", changes.Selected)
	}
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1/changes?path=main.go", &changes); code != 200 || changes.Selected == nil || changes.Selected.Patch != "+new" {
		t.Fatalf("selected patch: %d %+v", code, changes)
	}
	changes = apigen.RunChanges{}
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1/changes?path=main.go&context=all", &changes); code != 200 || changes.Selected == nil || changes.Selected.Patch != "+all" {
		t.Fatalf("patch with full context: %d %+v", code, changes)
	}
	var problem apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-missing/changes", &problem); code != 404 || problem.Error != "not_found" {
		t.Fatalf("missing changes: %d %+v", code, problem)
	}
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1/changes?path=nope", &problem); code != 400 || problem.Error != "bad_request" {
		t.Fatalf("invalid path: %d %+v", code, problem)
	}
	problem = apigen.Error{}
	if code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1/changes?path=main.go&context=900", &problem); code != 400 || problem.Error != "bad_request" {
		t.Fatalf("invalid context: %d %+v", code, problem)
	}
}

func TestProgressSkipsDesignRead(t *testing.T) {
	f := newFake()
	const list = "bd list --all --include-ephemeral --include-gates --limit 0 --json "
	f.Set(list+"--id bf-run-1", `[{"id":"bf-run-1","metadata":{"bf.flow":"full","bf.phase":"implementing"}}]`)
	f.Set(list+"--metadata-field bf.run_id=bf-run-1", "[]")
	srv, _ := newServer(t, f, pinger{})
	var result apigen.RunDetail
	code := getJSON(t, srv.URL+"/api/v1/runs/bf-run-1?progressOnly=true", &result)
	if code != 200 || result.Phase != "implementing" || len(result.Units) != 2 || result.Design != "" {
		t.Fatalf("unexpected progress response: %d %+v", code, result)
	}
}

func TestUpstreamFailureIs502(t *testing.T) {
	f := newFake()
	f.SetResponse("convoy list --json", gcexec.Response{
		Err: &gcexec.ExitError{Args: []string{"convoy", "list", "--json"}, ExitCode: 1, Stdout: []byte(failure), Stderr: "store unavailable"},
	})
	f.SetResponse("order list --json", gcexec.Response{Err: errors.New("gc: executable not found")})
	srv, _ := newServer(t, f, pinger{})
	for _, c := range []struct{ path, detail string }{
		{"/api/v1/runs", "store unavailable"},
		{"/api/v1/orders", "executable not found"},
	} {
		var e apigen.Error
		if code := getJSON(t, srv.URL+c.path, &e); code != 502 || e.Error != "gc_unavailable" {
			t.Fatalf("%s: %d %+v", c.path, code, e)
		}
		// The message is one sentence for a person; gc's output goes to detail.
		if e.Message != "Gas City could not be read." {
			t.Fatalf("%s: message %q", c.path, e.Message)
		}
		if !strings.Contains(e.Detail, c.detail) {
			t.Fatalf("%s: detail %q lacks %q", c.path, e.Detail, c.detail)
		}
	}
}

func TestUpstreamWriteFailureSaysNotCompleted(t *testing.T) {
	up := &livestate.UpstreamError{Op: "gc bulletfarm order enable", Code: "conflict",
		Detail: "order is locked\nsecond line", Err: errors.New("order is locked")}
	e, ok := upstream(fmt.Errorf("wrapped: %w", up))
	if !ok || e.Message != "Gas City did not complete the request." {
		t.Fatalf("upstream: %v %+v", ok, e)
	}
	if !strings.Contains(e.Detail, "gc bulletfarm order enable: conflict: order is locked") || !strings.Contains(e.Detail, "second line") {
		t.Fatalf("detail %q", e.Detail)
	}
	if _, ok := upstream(errors.New("plain")); ok {
		t.Fatal("a non-gc error must be left for the 500 handler")
	}
}

func TestListOrders(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var l apigen.OrderList
	if code := getJSON(t, srv.URL+"/api/v1/orders", &l); code != 200 {
		t.Fatalf("code %d", code)
	}
	if len(l.Orders) != 1 || l.Orders[0].ScopedName != "review-app" || l.Orders[0].Type != apigen.Formula {
		t.Fatalf("orders %+v", l)
	}
}

func TestUnknownAPIPathIsJSON404(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	var e apigen.Error
	if code := getJSON(t, srv.URL+"/api/v1/nope", &e); code != 404 || e.Error != "not_found" {
		t.Fatalf("%d %+v", code, e)
	}
}

func TestUIFallback(t *testing.T) {
	srv, _ := newServer(t, newFake(), pinger{})
	resp, err := http.Get(srv.URL + "/runs/bf-run-1")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if string(body) != "ui" {
		t.Fatalf("body %q", body)
	}
}

func TestRemoteRequestRefused(t *testing.T) {
	h := Handler(Options{Source: &livestate.Client{Runner: newFake()}, Store: pinger{}, Broker: events.NewBroker(0)})
	req := httptest.NewRequest(http.MethodGet, "/api/v1/runs", nil) // RemoteAddr 192.0.2.1
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "device_token_required") {
		t.Fatalf("%d %s", rec.Code, rec.Body.String())
	}
}

func TestEventsThroughMiddleware(t *testing.T) {
	srv, b := newServer(t, newFake(), pinger{})
	resp, err := http.Get(srv.URL + "/api/v1/events")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "text/event-stream" {
		t.Fatalf("%d %q", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
	sc := bufio.NewScanner(resp.Body)
	// Wait for the stream to open (retry line) before publishing.
	for sc.Scan() && !strings.HasPrefix(sc.Text(), "retry:") {
	}
	b.Publish(apigen.StateEvent{Type: apigen.RunAdded, Key: "bf-run-2"})
	for sc.Scan() {
		if sc.Text() == "event: run.added" {
			return
		}
	}
	t.Fatal("event not delivered")
}

func TestServeShutsDownWithOpenStream(t *testing.T) {
	b := events.NewBroker(0)
	h := Handler(Options{Source: &livestate.Client{Runner: newFake()}, Store: pinger{}, Broker: b})
	ctx, cancel := context.WithCancel(context.Background())
	addrc := make(chan net.Addr, 1)
	done := make(chan error, 1)
	go func() {
		done <- Serve(ctx, "127.0.0.1:0", h, 5*time.Second, slogDiscard(), func(a net.Addr) { addrc <- a })
	}()
	addr := <-addrc

	resp, err := http.Get("http://" + addr.String() + "/api/v1/events")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("Serve returned %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("shutdown blocked by an open event stream")
	}
}

func TestVersionAtLeast(t *testing.T) {
	for _, tc := range []struct {
		have, want string
		ok         bool
	}{
		{"1.4.2", "1.4.0", true},
		{"1.4.0", "1.4.0", true},
		{"v1.10.0", "1.4.0", true},
		{"1.3.9", "1.4.0", false},
		{"0.9", "1.4.0", false},
		{"1.5.0-rc1", "1.4.0", true},
		{"weird", "1.4.0", true},
	} {
		if got := versionAtLeast(tc.have, tc.want); got != tc.ok {
			t.Errorf("versionAtLeast(%q, %q) = %v", tc.have, tc.want, got)
		}
	}
}

func slogDiscard() *slog.Logger { return slog.New(slog.DiscardHandler) }

// LAN access names IPv4 interfaces; "tcp" with 0.0.0.0 would open IPv6 too.
func TestListenNetworkKeepsIPv4OnIPv4(t *testing.T) {
	for addr, want := range map[string]string{
		"0.0.0.0:7788": "tcp4", "127.0.0.1:7788": "tcp4", "192.0.2.20:7788": "tcp4",
		"[::1]:7788": "tcp", "[::]:7788": "tcp", "localhost:7788": "tcp", ":7788": "tcp",
	} {
		if got := listenNetwork(addr); got != want {
			t.Errorf("%s: %s, want %s", addr, got, want)
		}
	}
}

// Every read of a run answers an unknown id alike: not found, never the
// ordinary answer of a run that has no build, no QA or no questions.
func TestReadsOfAnUnknownRunAreNotFound(t *testing.T) {
	const missing = "Issue demo-nope not found\nHint: this ID may have never existed"
	fail := func(prefix string) gcexec.Response {
		return gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: prefix + "gc bd: answering from the rig \"demo\" store\n" + missing}}
	}
	f := newFake()
	f.Set("--rig demo bulletfarm env --host-runtime status demo-nope --json", `{"runId":"demo-nope","state":"stopped","url":"","message":"","log":""}`)
	f.SetResponse("--rig demo bd show --json --id=demo-nope", fail(""))
	f.SetResponse("--rig demo bulletfarm qa reports demo-nope --json", fail("qa: "))
	f.SetResponse("--rig demo bulletfarm design demo-nope --json", fail("design: "))
	f.SetResponse("bulletfarm questions demo-nope --rig demo --json", fail("design: "))
	f.SetResponse("--rig demo bulletfarm review-fixes demo-nope --json", fail("review-fixes: "))
	// A run that exists and has no build keeps its ordinary answer.
	f.Set("--rig demo bulletfarm env --host-runtime status demo-run --json", `{"runId":"demo-run","state":"stopped","url":"","message":"","log":""}`)
	f.Set("--rig demo bd show --json --id=demo-run", `[{"id":"demo-run","status":"open"}]`)
	srv := httptest.NewServer(apigen.Handler(apigen.NewStrictHandler(&api{source: &livestate.Client{Runner: f, Rig: "demo"}}, nil)))
	defer srv.Close()
	for _, read := range []string{"environment", "qa", "design", "questions", "review-feedback"} {
		var problem apigen.Error
		if code := getJSON(t, srv.URL+"/api/v1/runs/demo-nope/"+read, &problem); code != http.StatusNotFound || problem.Error != "not_found" || problem.Message != `No run with id "demo-nope".` {
			t.Errorf("%s: %d %+v", read, code, problem)
		}
	}
	var state apigen.RunEnvironment
	if code := getJSON(t, srv.URL+"/api/v1/runs/demo-run/environment", &state); code != http.StatusOK || state.State != "stopped" {
		t.Errorf("a run without a build: %d %+v", code, state)
	}
}
