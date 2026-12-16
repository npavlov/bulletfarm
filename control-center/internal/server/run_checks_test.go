package server

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const failingChecks = `{"runId":"bf-run-1","readAt":"2026-12-16T10:00:00Z","headSha":"abc","checksState":"failed",
	"counts":{"passed":1,"failed":1,"running":0,"skipped":0,"unknown":0},"checks":[
	{"id":"github-check:2","name":"lint","changeCheckState":"failed","required":true,"url":"https://example.org/2"},
	{"id":"github-check:1","name":"test","changeCheckState":"passed","required":true,"url":"https://example.org/1"}]}`

func checksCalls(f *gcexec.Fake, line string) int {
	n := 0
	for _, call := range f.Calls() {
		if call == line {
			n++
		}
	}
	return n
}

func readChecks(t *testing.T, url string, want int, into any) {
	t.Helper()
	res, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != want {
		t.Fatalf("%s: status %d, want %d", url, res.StatusCode, want)
	}
	if err := json.NewDecoder(res.Body).Decode(into); err != nil {
		t.Fatal(err)
	}
}

func TestRunChecksAreReadLiveWithAShortCache(t *testing.T) {
	const line = "bulletfarm checks bf-run-1 --json"
	f := newFake()
	f.Set(line, failingChecks)
	f.SetResponse("bulletfarm checks bf-missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "checks: bf-missing not found"}})
	f.SetResponse("bulletfarm checks bf-broken --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "checks: the bead store did not answer"}})
	srv, _ := newServer(t, f, pinger{})
	var checks apigen.RunChecks
	for range 3 {
		readChecks(t, srv.URL+"/api/v1/runs/bf-run-1/checks", http.StatusOK, &checks)
	}
	if checks.ChecksState != apigen.ChecksFailed || checks.HeadSha != "abc" || checks.Checks[0].Name != "lint" || checks.Counts.Failed != 1 {
		t.Fatalf("checks: %+v", checks)
	}
	if n := checksCalls(f, line); n != 1 {
		t.Fatalf("three views asked the forge %d times", n)
	}
	readChecks(t, srv.URL+"/api/v1/runs/bf-run-1/checks?refresh=true", http.StatusOK, &checks)
	if n := checksCalls(f, line); n != 2 {
		t.Fatalf("refresh did not ask the forge again: %d reads", n)
	}
	var problem apigen.Error
	readChecks(t, srv.URL+"/api/v1/runs/bf-missing/checks", http.StatusNotFound, &problem)
	readChecks(t, srv.URL+"/api/v1/runs/bf-broken/checks", http.StatusBadGateway, &problem)
}

func TestAStateThisBuildDoesNotKnowIsUnknown(t *testing.T) {
	f := newFake()
	f.Set("bulletfarm checks bf-run-1 --json", `{"runId":"bf-run-1","readAt":"2026-12-16T10:00:00Z","checksState":"green","checks":[{"id":"1","name":"test","changeCheckState":"fine"}]}`)
	srv, _ := newServer(t, f, pinger{})
	var checks apigen.RunChecks
	readChecks(t, srv.URL+"/api/v1/runs/bf-run-1/checks", http.StatusOK, &checks)
	if checks.ChecksState != apigen.ChecksUnknown || checks.Checks[0].ChangeCheckState != apigen.CICheckUnknown {
		t.Fatalf("checks: %+v", checks)
	}
}

// The runs list must not wait for the forge: its signal is a read of its own,
// with one command however many runs finished.
func TestTheRunsListDoesNotReadTheForge(t *testing.T) {
	const line = "bulletfarm checks --json"
	f := newFake()
	f.Set(line, `{"readAt":"2026-12-16T10:00:00Z","omitted":3,"runs":[{"runId":"bf-a","headSha":"a","checksState":"failed"},{"runId":"bf-b","headSha":"b","checksState":"unknown","reason":"rate limited"}]}`)
	srv, _ := newServer(t, f, pinger{})
	var runs apigen.RunList
	readChecks(t, srv.URL+"/api/v1/runs", http.StatusOK, &runs)
	if n := checksCalls(f, line); n != 0 {
		t.Fatalf("the runs list read the forge %d times", n)
	}
	var list apigen.RunChecksList
	readChecks(t, srv.URL+"/api/v1/run-checks", http.StatusOK, &list)
	readChecks(t, srv.URL+"/api/v1/run-checks", http.StatusOK, &list)
	if len(list.Runs) != 2 || list.Runs[0].ChecksState != apigen.ChecksFailed || list.Runs[1].Reason != "rate limited" || list.Omitted != 3 {
		t.Fatalf("list: %+v", list)
	}
	if n := checksCalls(f, line); n != 1 {
		t.Fatalf("two views asked the forge %d times", n)
	}
}

func TestLiveCache(t *testing.T) {
	c := newLiveCache[int](time.Minute)
	now := time.Now()
	c.now = func() time.Time { return now }
	var reads atomic.Int32
	read := func(context.Context) (int, error) { return int(reads.Add(1)), nil }
	ctx := context.Background()
	want := func(fresh bool, want int) {
		t.Helper()
		if got, err := c.get(ctx, "run", fresh, read); err != nil || got != want {
			t.Fatalf("got %d, %v; want %d", got, err, want)
		}
	}
	want(false, 1)
	want(false, 1)
	want(true, 2)
	now = now.Add(time.Minute)
	want(false, 3)
	c.forget("run")
	want(false, 4)
	// A failed read is not served again.
	if _, err := c.get(ctx, "bad", false, func(context.Context) (int, error) { return 0, errors.New("down") }); err == nil {
		t.Fatal("expected the failure")
	}
	if got, err := c.get(ctx, "bad", false, read); err != nil || got != 5 {
		t.Fatalf("after a failure: %d, %v", got, err)
	}
	// A request that gives up leaves the read running for the next one.
	release := make(chan struct{})
	gone, cancel := context.WithCancel(ctx)
	cancel()
	slow := func(ctx context.Context) (int, error) { <-release; return 42, ctx.Err() }
	if _, err := c.get(gone, "slow", false, slow); !errors.Is(err, context.Canceled) {
		t.Fatalf("expected the request's own cancellation, got %v", err)
	}
	close(release)
	if got, err := c.get(ctx, "slow", false, read); err != nil || got != 42 {
		t.Fatalf("joined read: %d, %v", got, err)
	}
}
