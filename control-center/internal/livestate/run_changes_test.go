package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestGetRunChangesUsesPackCommand(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm changes bf-run-1 --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","headCommit":"def","branch":"bulletfarm/run-bf-run-1","totals":{"files":2,"added":3,"removed":1},"files":[{"path":"new.go","oldPath":"old.go","status":"renamed","binary":false,"added":3,"removed":1,"scope":"uncommitted"},{"path":"logo.png","oldPath":"","status":"added","binary":true,"scope":"untracked"}]}`)
	f.Set("bulletfarm changes bf-run-1 --path new.go --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[],"selected":{"path":"new.go","oldPath":"old.go","status":"renamed","binary":false,"scope":"committed","patch":"@@ -1 +1 @@\n-old\n+new\n"}}`)
	f.Set("bulletfarm changes bf-run-1 --path new.go --context all --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[],"selected":{"path":"new.go","oldPath":"old.go","status":"renamed","binary":false,"scope":"committed","patch":"@@ -1,9 +1,9 @@\n","truncated":true,"lines":9000}}`)
	client := &Client{Runner: f}
	result, err := client.GetRunChanges(context.Background(), "bf-run-1", "", "")
	if err != nil || len(result.Files) != 2 || result.Files[0].OldPath != "old.go" || result.Selected != nil {
		t.Fatalf("changes = %+v, %v", result, err)
	}
	if result.HeadCommit != "def" || result.Branch == "" || result.Totals == nil || result.Totals.Added != 3 {
		t.Fatalf("head, branch and totals = %+v", result)
	}
	if first := result.Files[0]; first.Added == nil || *first.Added != 3 || first.Scope != "uncommitted" {
		t.Fatalf("counts and scope = %+v", first)
	}
	if binary := result.Files[1]; binary.Added != nil || binary.Removed != nil || binary.Scope != "untracked" {
		t.Fatalf("binary counts = %+v", binary)
	}
	result, err = client.GetRunChanges(context.Background(), "bf-run-1", "new.go", "")
	if err != nil || result.Selected == nil || result.Selected.Patch == "" {
		t.Fatalf("selected patch = %+v, %v", result, err)
	}
	result, err = client.GetRunChanges(context.Background(), "bf-run-1", "new.go", "all")
	if err != nil || result.Selected == nil || !result.Selected.Truncated || result.Selected.Lines != 9000 {
		t.Fatalf("context and truncation = %+v, %v", result, err)
	}
}

func TestGetRunChangesFailures(t *testing.T) {
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm changes missing --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: run missing not found"}})
	f.SetResponse("bulletfarm changes bf-run-1 --path nope --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "changes: path is not changed in run bf-run-1: nope"}})
	client := &Client{Runner: f}
	if _, err := client.GetRunChanges(context.Background(), "missing", "", ""); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing error = %v", err)
	}
	if _, err := client.GetRunChanges(context.Background(), "bf-run-1", "nope", ""); !errors.Is(err, ErrInvalidChangePath) {
		t.Fatalf("path error = %v", err)
	}
	if _, err := client.GetRunChanges(context.Background(), "--help", "", ""); !errors.Is(err, ErrNotFound) || len(f.Calls()) != 2 {
		t.Fatalf("flag-like id reached gc: %v, %v", err, f.Calls())
	}
	for _, lines := range []string{"2", "501", "1000", "-3", "all ", "--json", "1e2"} {
		if _, err := client.GetRunChanges(context.Background(), "bf-run-1", "nope", lines); !errors.Is(err, ErrInvalidChangeContext) {
			t.Fatalf("context %q error = %v", lines, err)
		}
	}
	if len(f.Calls()) != 2 {
		t.Fatalf("invalid context reached gc: %v", f.Calls())
	}
}

func TestValidChangeContext(t *testing.T) {
	for _, lines := range []string{"", "all", "3", "20", "500", "007"} {
		if !ValidChangeContext(lines) {
			t.Fatalf("%q rejected", lines)
		}
	}
}
