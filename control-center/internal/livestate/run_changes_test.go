package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestGetRunChangesUsesPackCommand(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm changes bf-run-1 --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[{"path":"new.go","oldPath":"old.go","status":"renamed","binary":false}]}`)
	f.Set("bulletfarm changes bf-run-1 --path new.go --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[],"selected":{"path":"new.go","oldPath":"old.go","status":"renamed","binary":false,"patch":"@@ -1 +1 @@\n-old\n+new\n"}}`)
	client := &Client{Runner: f}
	result, err := client.GetRunChanges(context.Background(), "bf-run-1", "")
	if err != nil || len(result.Files) != 1 || result.Files[0].OldPath != "old.go" {
		t.Fatalf("changes = %+v, %v", result, err)
	}
	result, err = client.GetRunChanges(context.Background(), "bf-run-1", "new.go")
	if err != nil || result.Selected.Patch == "" {
		t.Fatalf("selected patch = %+v, %v", result, err)
	}
}

func TestGetRunChangesFailures(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm changes missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: run missing not found"}})
	f.SetResponse("bulletfarm changes bf-run-1 --path nope --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: path is not changed in run bf-run-1: nope"}})
	client := &Client{Runner: f}
	if _, err := client.GetRunChanges(context.Background(), "missing", ""); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing error = %v", err)
	}
	if _, err := client.GetRunChanges(context.Background(), "bf-run-1", "nope"); !errors.Is(err, ErrInvalidChangePath) {
		t.Fatalf("path error = %v", err)
	}
	if _, err := client.GetRunChanges(context.Background(), "--help", ""); !errors.Is(err, ErrNotFound) || len(f.Calls()) != 2 {
		t.Fatalf("flag-like id reached gc: %v, %v", err, f.Calls())
	}
}
