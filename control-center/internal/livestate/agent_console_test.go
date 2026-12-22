package livestate

import (
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// The pack checks whose tmux session it is; an answer that names another
// agent, or a tmux or socket that is not a full path, is refused.
func TestPrepareAgentConsole(t *testing.T) {
	f := gcexec.NewFake()
	c := Client{Runner: f, Rig: "demo"}
	session := func(id, state string) {
		f.Set("bd show "+id+" --json", `[{"id":"`+id+`","issue_type":"session","status":"open","metadata":{"template":"demo/bulletfarm.backend","state":"`+state+`"}}]`)
	}
	f.Set("--rig demo session list --state active --template demo/bulletfarm.backend --json", `{"ok":true,"sessions":[
		{"id":"demo-1","template":"demo/bulletfarm.backend","session_name":"worker-1","state":"active"},
		{"id":"demo-3","template":"demo/bulletfarm.backend","session_name":"worker-3","state":"active"}]}`)
	attach := "--rig demo bulletfarm agents attach "
	good := `{"ok":true,"agent":"demo-1","session":"worker-1","target":"$5","tmux":"/usr/bin/tmux","socket":"/tmp/tmux-1/demo"}`
	session("demo-1", "active")
	f.Set(attach+"demo-1 --json", good)
	target, err := c.PrepareAgentConsole(t.Context(), "demo-1")
	if err != nil || target != (AgentConsoleTarget{Agent: "demo-1", Session: "worker-1", Target: "$5", Tmux: "/usr/bin/tmux", Socket: "/tmp/tmux-1/demo"}) {
		t.Fatalf("console: %+v, %v", target, err)
	}

	session("demo-3", "active")
	for name, answer := range map[string]string{
		"another agent":   good,
		"name as target":  `{"ok":true,"agent":"demo-3","session":"worker-3","target":"worker-3","tmux":"/usr/bin/tmux","socket":"/tmp/s"}`,
		"relative tmux":   `{"ok":true,"agent":"demo-3","session":"worker-3","target":"$5","tmux":"tmux","socket":"/tmp/s"}`,
		"relative socket": `{"ok":true,"agent":"demo-3","session":"worker-3","target":"$5","tmux":"/usr/bin/tmux","socket":"s"}`,
	} {
		f.Set(attach+"demo-3 --json", answer)
		var up *UpstreamError
		if _, err := c.PrepareAgentConsole(t.Context(), "demo-3"); !errors.As(err, &up) {
			t.Errorf("%s accepted: %v", name, err)
		}
	}

	var refused *TerminalError
	f.SetResponse(attach+"demo-3 --json", gcexec.Response{Err: &gcexec.ExitError{
		ExitCode: 2, Stdout: []byte(`{"ok":false,"error":{"code":"tmux_missing","message":"install tmux and try again"}}`)}})
	if _, err := c.PrepareAgentConsole(t.Context(), "demo-3"); !errors.As(err, &refused) || refused.Code != "tmux_missing" {
		t.Fatalf("tmux missing: %v", err)
	}
	session("demo-2", "asleep")
	if _, err := c.PrepareAgentConsole(t.Context(), "demo-2"); !errors.As(err, &refused) || refused.Code != "agent_inactive" {
		t.Fatalf("agent that does not run: %v", err)
	}
	if _, err := c.PrepareAgentConsole(t.Context(), "../demo"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("path as agent: %v", err)
	}
}
