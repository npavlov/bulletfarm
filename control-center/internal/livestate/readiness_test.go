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
	failed := `{"city":"/tmp/city","ready":false,"checks":[{"name":"forge","ok":false,"detail":"gh is not logged in"}]}`
	f.SetResponse("bulletfarm preflight --json --rig app", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(failed)}})
	f.Set("bulletfarm doctor --json --rig app", `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":""}]}`)
	c := &Client{Runner: f, Rig: "app"}

	ready, checks, err := c.ReadinessChecks(context.Background(), apigen.ReadinessPreflight)
	if err != nil || ready || len(checks) != 1 || checks[0].Name != "forge" || checks[0].Ok || checks[0].Fix != "" {
		t.Fatalf("preflight: %v %+v %v", ready, checks, err)
	}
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
