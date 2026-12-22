package server

import (
	"net/http"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

const finishedBehind = `{"runId":"bf-run-1","target":"main","targetCommit":"abc","behind":2,"verifiedBase":"def","sameFileCount":0,"sameFiles":[],
	"worktree":true,"changeState":"open","update":{"available":true},"localBuild":{"available":true}}`

func TestARunsPositionIsReadOnRequestWithAShortCache(t *testing.T) {
	const line = "bulletfarm update bf-run-1 --check --json"
	f := newFake()
	f.Set(line, finishedBehind)
	f.Set("bulletfarm update bf-run-1 --json", `{"runId":"bf-run-1","phase":"updating","target":"main","targetCommit":"abc","behind":2,"merge":"clean","spendsTokens":false,"summary":"merged"}`)
	srv, _ := newServer(t, f, pinger{})
	url := srv.URL + "/api/v1/runs/bf-run-1/update"
	if n := checksCalls(f, line); n != 0 {
		t.Fatalf("origin was asked %d times before anyone looked", n)
	}
	var status apigen.RunUpdateStatus
	for range 3 {
		readChecks(t, url, http.StatusOK, &status)
	}
	if status.Behind == nil || *status.Behind != 2 || status.VerifiedBase != "def" || status.SameFileCount == nil || *status.SameFileCount != 0 {
		t.Fatalf("status: %+v", status)
	}
	if n := checksCalls(f, line); n != 1 {
		t.Fatalf("three views asked origin %d times", n)
	}
	readChecks(t, url+"?refresh=true", http.StatusOK, &status)
	if n := checksCalls(f, line); n != 2 {
		t.Fatalf("refresh did not ask again: %d reads", n)
	}
	res, err := http.Post(url, "application/json", nil)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusOK {
		t.Fatalf("update: status %d", res.StatusCode)
	}
	readChecks(t, url, http.StatusOK, &status)
	if n := checksCalls(f, line); n != 3 {
		t.Fatalf("an update left the old position in memory: %d reads", n)
	}
}

func TestAnUnknownPositionKeepsItsReasonAndIsAskedAgain(t *testing.T) {
	const line = "bulletfarm update bf-run-1 --check --json"
	f := newFake()
	f.Set(line, `{"runId":"bf-run-1","target":"main","behindUnknown":"main could not be fetched from origin: no route","worktree":true,"changeState":"open",
		"update":{"available":false,"reason":"main could not be fetched from origin: no route"},"localBuild":{"available":true}}`)
	srv, _ := newServer(t, f, pinger{})
	for range 2 {
		var status apigen.RunUpdateStatus
		readChecks(t, srv.URL+"/api/v1/runs/bf-run-1/update", http.StatusOK, &status)
		if status.Behind != nil || status.BehindUnknown == "" {
			t.Fatalf("status: %+v", status)
		}
	}
	if n := checksCalls(f, line); n != 2 {
		t.Fatalf("an unread position was served from memory: %d reads", n)
	}
}
