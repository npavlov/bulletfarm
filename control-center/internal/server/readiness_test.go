package server

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

const (
	doctorReady = `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":""},{"name":"forge-auth","ok":true,"detail":"github authenticated","fix":""}]}`
	doctorFail  = `{"ready":false,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":"stray"},{"name":"forge-auth","ok":false,"detail":"github login unavailable","fix":"Run gh auth login"}]}`
	preflightNo = `{"city":"/tmp/city","ready":false,"checks":[{"name":"store-rig","ok":true,"detail":"pinned and reachable","fix":""},{"name":"forge","ok":false,"detail":"gh is not logged in as gates see it","fix":"run gh auth login"},{"name":"forge-push","ok":false,"detail":"the rig has no commit to test a push with","fix":"commit to it, then run preflight again"}]}`
)

func postReadiness(t *testing.T, url string) apigen.Readiness {
	t.Helper()
	resp, err := http.Post(url+"/api/v1/readiness", "application/json", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusAccepted {
		t.Fatalf("POST readiness: %d", resp.StatusCode)
	}
	var out apigen.Readiness
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	return out
}

// awaitReadiness polls until the run in progress has finished.
func awaitReadiness(t *testing.T, url string) apigen.Readiness {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for {
		var r apigen.Readiness
		if code := getJSON(t, url+"/api/v1/readiness", &r); code != http.StatusOK {
			t.Fatalf("GET readiness: %d", code)
		}
		if !r.Running {
			return r
		}
		if time.Now().After(deadline) {
			t.Fatalf("readiness still running: %+v", r)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

// A page read runs nothing: before the first run both sources say so.
func TestReadinessNotRunUntilAsked(t *testing.T) {
	f := newFake()
	srv, _ := newServer(t, f, pinger{})
	var r apigen.Readiness
	getJSON(t, srv.URL+"/api/v1/readiness", &r)
	if r.Running || r.Ready != nil || r.CheckedAt != nil || len(r.Sources) != 2 {
		t.Fatalf("readiness before a run: %+v", r)
	}
	for _, s := range r.Sources {
		if s.State != apigen.ReadinessNotRun || s.Checks == nil || len(s.Checks) != 0 {
			t.Fatalf("source before a run: %+v", s)
		}
	}
	if r.Sources[0].Id != apigen.ReadinessDoctor || r.Sources[1].Id != apigen.ReadinessPreflight || r.Sources[1].Command != "gc bulletfarm preflight" {
		t.Fatalf("sources: %+v", r.Sources)
	}
	for _, call := range f.Calls() {
		if strings.HasPrefix(call, "bulletfarm ") {
			t.Fatalf("a read ran %q", call)
		}
	}
}

func TestReadinessReady(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm doctor --json", doctorReady)
	f.Set("bulletfarm preflight --json", `{"city":"/tmp/city","ready":true,"checks":[{"name":"forge-push","ok":true,"detail":"origin accepts a push"}]}`)
	srv, _ := newServer(t, f, pinger{})
	started := postReadiness(t, srv.URL)
	if started.StartedAt == nil {
		t.Fatalf("start: %+v", started)
	}
	r := awaitReadiness(t, srv.URL)
	if r.Ready == nil || !*r.Ready || r.CheckedAt == nil || r.CheckedAt.Before(*r.StartedAt) {
		t.Fatalf("readiness: %+v", r)
	}
	for _, s := range r.Sources {
		if s.State != apigen.ReadinessReady || s.CheckedAt == nil || len(s.Checks) == 0 {
			t.Fatalf("source: %+v", s)
		}
	}
}

// Both verbs exit 1 when a check fails and still print their checks; the
// suggested fix is kept for failed checks only.
func TestReadinessNotReady(t *testing.T) {
	f := newFake()
	f.SetResponse("bulletfarm doctor --json", gcexec.Response{Stdout: []byte(doctorFail),
		Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(doctorFail)}})
	f.SetResponse("bulletfarm preflight --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(preflightNo)}})
	srv, _ := newServer(t, f, pinger{})
	postReadiness(t, srv.URL)
	r := awaitReadiness(t, srv.URL)
	if r.Ready == nil || *r.Ready {
		t.Fatalf("ready: %+v", r)
	}
	doctor, preflight := r.Sources[0], r.Sources[1]
	if doctor.State != apigen.ReadinessNotReady || len(doctor.Checks) != 2 {
		t.Fatalf("doctor: %+v", doctor)
	}
	if doctor.Checks[0].Fix != "" || doctor.Checks[1].Fix != "Run gh auth login" || doctor.Checks[1].Ok {
		t.Fatalf("doctor checks: %+v", doctor.Checks)
	}
	if preflight.State != apigen.ReadinessNotReady || len(preflight.Checks) != 3 || preflight.Checks[2].Name != "forge-push" ||
		!strings.Contains(preflight.Checks[2].Detail, "no commit") {
		t.Fatalf("preflight: %+v", preflight)
	}
	if preflight.Checks[0].Fix != "" || preflight.Checks[1].Fix != "run gh auth login" ||
		preflight.Checks[2].Fix != "commit to it, then run preflight again" {
		t.Fatalf("preflight fixes: %+v", preflight.Checks)
	}
}

// A verb that cannot run (exit 2: no city) makes its source unavailable
// with gc's output, while the other source still reports.
func TestReadinessVerbUnavailable(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm doctor --json", doctorReady)
	f.SetResponse("bulletfarm preflight --json", gcexec.Response{Err: &gcexec.ExitError{
		Args: []string{"bulletfarm", "preflight", "--json"}, ExitCode: 2, Stderr: "bulletfarm: no city found; pass --city"}})
	srv, _ := newServer(t, f, pinger{})
	postReadiness(t, srv.URL)
	r := awaitReadiness(t, srv.URL)
	if r.Ready == nil || *r.Ready || r.Sources[0].State != apigen.ReadinessReady {
		t.Fatalf("readiness: %+v", r)
	}
	preflight := r.Sources[1]
	if preflight.State != apigen.ReadinessUnavailable || len(preflight.Checks) != 0 || !strings.Contains(preflight.Detail, "no city found") {
		t.Fatalf("preflight: %+v", preflight)
	}
}

// Output that is not the verb's result is not read as passing checks.
func TestReadinessBadOutput(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm doctor --json", `{"checks":[]}`)
	f.SetResponse("bulletfarm preflight --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte("not json")}})
	srv, _ := newServer(t, f, pinger{})
	postReadiness(t, srv.URL)
	r := awaitReadiness(t, srv.URL)
	for _, s := range r.Sources {
		if s.State != apigen.ReadinessUnavailable || s.Detail == "" {
			t.Fatalf("source: %+v", s)
		}
	}
}

// blockingRunner holds preflight while held is set, so a test can see a run
// in progress.
type blockingRunner struct {
	*gcexec.Fake
	held    atomic.Bool
	release chan struct{}
}

func (b *blockingRunner) Run(ctx context.Context, args ...string) ([]byte, error) {
	if strings.Join(args, " ") == "bulletfarm preflight --json" && b.held.Load() {
		<-b.release
	}
	return b.Fake.Run(ctx, args...)
}

func countCalls(f *gcexec.Fake, cmdline string) int {
	n := 0
	for _, call := range f.Calls() {
		if call == cmdline {
			n++
		}
	}
	return n
}

// While a run is in progress, the last result stays readable with its time,
// each source shows it is running, and a second request joins the run.
func TestReadinessRunInProgress(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm doctor --json", doctorReady)
	f.Set("bulletfarm preflight --json", preflightNo)
	runner := &blockingRunner{Fake: f, release: make(chan struct{})}
	srv := httptest.NewServer(Handler(Options{Source: &livestate.Client{Runner: runner}, Store: pinger{}}))
	t.Cleanup(srv.Close)

	postReadiness(t, srv.URL)
	first := awaitReadiness(t, srv.URL)
	if first.Sources[1].State != apigen.ReadinessNotReady || first.Sources[1].CheckedAt == nil {
		t.Fatalf("first run: %+v", first)
	}

	runner.held.Store(true)
	started := postReadiness(t, srv.URL)
	if !started.Running || started.Sources[1].State != apigen.ReadinessRunning {
		t.Fatalf("second run: %+v", started)
	}
	if len(started.Sources[1].Checks) != 3 || !started.Sources[1].CheckedAt.Equal(*first.Sources[1].CheckedAt) {
		t.Fatalf("the last result is not kept while running: %+v", started.Sources[1])
	}
	joined := postReadiness(t, srv.URL)
	if !joined.Running || !joined.StartedAt.Equal(*started.StartedAt) {
		t.Fatalf("second request did not join the run: %+v", joined)
	}
	close(runner.release)
	after := awaitReadiness(t, srv.URL)
	if after.Running || after.Sources[1].State != apigen.ReadinessNotReady || after.CheckedAt.Before(*started.StartedAt) {
		t.Fatalf("after: %+v", after)
	}
	if n := countCalls(f, "bulletfarm preflight --json"); n != 2 {
		t.Fatalf("preflight ran %d times, want 2 (the joined request must not start it)", n)
	}
}
