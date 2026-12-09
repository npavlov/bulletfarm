package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestReadinessChecks(t *testing.T) {
	f := gcexec.NewFake()
	failed := `{"city":"/tmp/city","ready":false,"checks":[` +
		`{"name":"gc-version","ok":true,"detail":"1.5.1 (>= 1.5.1)","fix":""},` +
		`{"name":"forge","ok":false,"detail":"gh is not logged in","fix":"run gh auth login --hostname github.com"}],"roles":[]}`
	f.SetResponse("bulletfarm preflight --json --rig app", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(failed)}})
	f.Set("bulletfarm doctor --json --rig app", `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":""}]}`)
	c := &Client{Runner: f, Rig: "app"}

	ready, checks, err := c.ReadinessChecks(context.Background(), apigen.ReadinessPreflight)
	if err != nil || ready || len(checks) != 2 {
		t.Fatalf("preflight: %v %+v %v", ready, checks, err)
	}
	if got := checks[1]; got.Name != "forge" || got.Ok || got.Detail != "gh is not logged in" || got.Fix != "run gh auth login --hostname github.com" {
		t.Fatalf("preflight's failed check keeps its fix apart from its detail: %+v", got)
	}
	if checks[0].Fix != "" {
		t.Fatalf("a passed check has no fix: %+v", checks[0])
	}

	// A pack older than preflight's fix field: the failed check has none.
	f.SetResponse("bulletfarm preflight --json --rig app", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stdout: []byte(`{"city":"/tmp/city","ready":false,"checks":[{"name":"forge","ok":false,"detail":"gh is not logged in"}]}`)}})
	ready, checks, err = c.ReadinessChecks(context.Background(), apigen.ReadinessPreflight)
	if err != nil || ready || len(checks) != 1 || checks[0].Ok || checks[0].Fix != "" {
		t.Fatalf("preflight without fix: %v %+v %v", ready, checks, err)
	}

	// A passed check's fix is dropped even when the verb gives one.
	f.Set("bulletfarm doctor --json --rig app", `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":"stale advice"}]}`)
	if _, checks, err := c.ReadinessChecks(context.Background(), apigen.ReadinessDoctor); err != nil || checks[0].Fix != "" {
		t.Fatalf("passed check kept a fix: %+v %v", checks, err)
	}
	f.Set("bulletfarm doctor --json --rig app", `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":""}]}`)
	ready, checks, err = c.ReadinessChecks(context.Background(), apigen.ReadinessDoctor)
	if err != nil || !ready || len(checks) != 1 {
		t.Fatalf("doctor: %v %+v %v", ready, checks, err)
	}

	f.SetResponse("bulletfarm doctor --json --rig app", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "doctor: unexpected arguments"}})
	_, _, err = c.ReadinessChecks(context.Background(), apigen.ReadinessDoctor)
	var up *UpstreamError
	if !errors.As(err, &up) || up.Detail != "doctor: unexpected arguments" {
		t.Fatalf("exit 2: %v", err)
	}
	if _, _, err := c.ReadinessChecks(context.Background(), "status"); err == nil {
		t.Fatal("an unknown verb ran")
	}
}
