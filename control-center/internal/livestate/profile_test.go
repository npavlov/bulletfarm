package livestate

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestProjectProfileUsesTheConfiguredRig(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig app bulletfarm profile show --json", `{"state":"initial draft","source":"template","profile":"schema = 1\n","profile_sha256":"abc","verification":null,"verification_run":null}`)
	f.Set("--rig app bulletfarm profile verify --background --json", `{"state":"draft","source":"draft","profile":"schema = 1\n","profile_sha256":"abc","verification_run":{"running":true,"profile_sha256":"abc","started_at":"2026-12-08T10:00:00Z","log":""}}`)
	client := &Client{Runner: f, Rig: "app"}
	state, err := client.ProjectProfile(context.Background(), "show", "", "")
	if err != nil || state.State != "initial draft" || state.Verification != nil {
		t.Fatalf("show: %+v %v", state, err)
	}
	state, err = client.ProjectProfile(context.Background(), "verify", "", "")
	if err != nil || state.VerificationRun == nil || !state.VerificationRun.Running {
		t.Fatalf("verification is started in the background: %+v %v", state, err)
	}
}

func TestProjectProfileSeparatesRefusalsFromFailures(t *testing.T) {
	digest := strings.Repeat("0", 64)
	f := gcexec.NewFake()
	f.SetResponse("bulletfarm profile approve --if-sha256 "+digest+" --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "warning: config\nprofile: review and verify the draft before approval\n"}})
	f.SetResponse("bulletfarm profile show --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "gc: no city"}})
	client := &Client{Runner: f}
	_, err := client.ProjectProfile(context.Background(), "approve", "", digest)
	if !errors.Is(err, ErrProfileAction) || !strings.HasSuffix(err.Error(), "review and verify the draft before approval") {
		t.Fatalf("refusal: %v", err)
	}
	_, err = client.ProjectProfile(context.Background(), "show", "", "")
	var up *UpstreamError
	if errors.Is(err, ErrProfileAction) || !errors.As(err, &up) {
		t.Fatalf("gc failure must stay upstream: %v", err)
	}
	if _, err := client.ProjectProfile(context.Background(), "edit", "x", "not-a-digest"); !errors.Is(err, ErrProfileAction) {
		t.Fatalf("an invalid digest is refused before gc runs: %v", err)
	}
	if calls := f.Calls(); len(calls) != 2 {
		t.Fatalf("unexpected gc calls: %v", calls)
	}
}
