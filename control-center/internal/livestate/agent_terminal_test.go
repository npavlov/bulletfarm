package livestate

import (
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestOpenAgentTerminalLaunchesOnlyTheActiveRigSession(t *testing.T) {
	f := gcexec.NewFake()
	c := Client{Runner: f, Rig: "demo"}
	f.Set("--rig demo session list --state all --json", `{"ok":true,"sessions":[
		{"id":"agent-a","template":"demo/bulletfarm.backend","session_name":"native","state":"active"},
		{"id":"agent-b","template":"other/bulletfarm.backend","session_name":"foreign","state":"active"},
		{"id":"agent-c","template":"demo/bulletfarm.backend","session_name":"dormant","state":"suspended"}]}`)
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --status in_progress --has-metadata-key gc.session_id --json", "[]")
	f.Set("--rig demo bulletfarm agents --desktop attach agent-a", "")
	if err := c.OpenAgentTerminal(t.Context(), "agent-a"); err != nil {
		t.Fatal(err)
	}
	if err := c.OpenAgentTerminal(t.Context(), "agent-b"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("foreign rig: %v", err)
	}
	if err := c.OpenAgentTerminal(t.Context(), "agent-c"); !errors.Is(err, ErrTerminalUnavailable) {
		t.Fatalf("suspended session: %v", err)
	}
}
