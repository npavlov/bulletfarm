package livestate

import (
	"errors"
	"fmt"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestPrepareTerminalAsksThePackForTheSessionAndLauncher(t *testing.T) {
	f := gcexec.NewFake()
	c := Client{Runner: f, Rig: "demo"}
	session := `{"ok":true,"run":"demo-1","session":"bulletfarm-demo-1-0123456789ab","worktree":"/work/demo-1/run","tmux":"/usr/bin/tmux","socket":"/tmp/tmux-1/default","attached":1,"opened":%q}`
	f.Set("--rig demo bulletfarm terminal demo-1 --json", fmt.Sprintf(session, ""))
	f.Set("--rig demo bulletfarm terminal demo-1 --open claude --json", fmt.Sprintf(session, "claude"))
	f.Set("--rig demo bulletfarm terminal demo-1 --open ide --json", `{"ok":true,"run":"demo-1","worktree":"/work/demo-1/run","opened":"ide","program":"code"}`)

	target, err := c.PrepareTerminal(t.Context(), "demo-1", "")
	if err != nil || target.Session != "bulletfarm-demo-1-0123456789ab" || target.Socket != "/tmp/tmux-1/default" || target.Attached != 1 {
		t.Fatalf("session: %+v, %v", target, err)
	}
	if target, err = c.PrepareTerminal(t.Context(), "demo-1", "claude"); err != nil || target.Opened != "claude" {
		t.Fatalf("claude: %+v, %v", target, err)
	}
	if target, err = c.PrepareTerminal(t.Context(), "demo-1", "ide"); err != nil || target.Program != "code" {
		t.Fatalf("ide: %+v, %v", target, err)
	}
	var refused *TerminalError
	if _, err := c.PrepareTerminal(t.Context(), "demo-1", "editor"); !errors.As(err, &refused) {
		t.Fatalf("unknown launcher: %v", err)
	}
	if _, err := c.PrepareTerminal(t.Context(), "../demo", ""); !errors.Is(err, ErrNotFound) {
		t.Fatalf("path as run: %v", err)
	}
}

func TestPrepareTerminalReportsRefusalsAndRejectsForeignSessions(t *testing.T) {
	f := gcexec.NewFake()
	c := Client{Runner: f}
	f.SetResponse("bulletfarm terminal demo-1 --json", gcexec.Response{Err: &gcexec.ExitError{
		ExitCode: 2, Stdout: []byte(`{"ok":false,"error":{"code":"tmux_missing","message":"install tmux and try again"}}`),
		Stderr: "bulletfarm: terminal: install tmux and try again",
	}})
	var refused *TerminalError
	if _, err := c.PrepareTerminal(t.Context(), "demo-1", ""); !errors.As(err, &refused) || refused.Code != "tmux_missing" || refused.Message != "install tmux and try again" {
		t.Fatalf("tmux missing: %v", err)
	}
	for _, tc := range []struct{ name, run, out string }{
		{"another run", "demo-2", `{"ok":true,"run":"demo-7","session":"bulletfarm-demo-7-0123456789ab","worktree":"/w","tmux":"/usr/bin/tmux","socket":"","attached":0,"opened":""}`},
		{"foreign session", "demo-3", `{"ok":true,"run":"demo-3","session":"work","worktree":"/w","tmux":"/usr/bin/tmux","socket":"","attached":0,"opened":""}`},
		{"relative tmux", "demo-4", `{"ok":true,"run":"demo-4","session":"bulletfarm-demo-4-0123456789ab","worktree":"/w","tmux":"tmux","socket":"","attached":0,"opened":""}`},
		{"relative socket", "demo-5", `{"ok":true,"run":"demo-5","session":"bulletfarm-demo-5-0123456789ab","worktree":"/w","tmux":"/usr/bin/tmux","socket":"s","attached":0,"opened":""}`},
		{"relative worktree", "demo-6", `{"ok":true,"run":"demo-6","session":"bulletfarm-demo-6-0123456789ab","worktree":"w","tmux":"/usr/bin/tmux","socket":"","attached":0,"opened":""}`},
	} {
		f.Set("bulletfarm terminal "+tc.run+" --json", tc.out)
		var up *UpstreamError
		if _, err := c.PrepareTerminal(t.Context(), tc.run, ""); !errors.As(err, &up) {
			t.Fatalf("%s accepted: %v", tc.name, err)
		}
	}
}
