package server

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/creack/pty"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// attachTmux runs `tmux attach-session -t =<session>` under a new
// pseudo-terminal, against the socket the pack created the session on. It
// is pure Go (no cgo) on macOS and Linux.
func attachTmux(_ context.Context, target livestate.TerminalTarget, cols, rows uint16) (TerminalProcess, error) {
	if !filepath.IsAbs(target.Tmux) || target.Session == "" {
		return nil, errors.New("no tmux session to attach to")
	}
	var args []string
	if target.Socket != "" {
		args = append(args, "-S", target.Socket)
	}
	args = append(args, "attach-session", "-t", "="+target.Session)
	cmd := exec.Command(target.Tmux, args...)
	cmd.Env = terminalEnv(os.Environ())
	f, err := pty.StartWithSize(cmd, &pty.Winsize{Cols: cols, Rows: rows})
	if err != nil {
		return nil, fmt.Errorf("start tmux client: %w", err)
	}
	p := &ptyProcess{File: f, cmd: cmd, exited: make(chan struct{})}
	go func() {
		_ = cmd.Wait()
		close(p.exited)
	}()
	return p, nil
}

// terminalEnv is the service's environment for the tmux client: never
// nested in another tmux client, and drawing for xterm.js.
func terminalEnv(env []string) []string {
	out := make([]string, 0, len(env)+2)
	for _, kv := range env {
		name, _, _ := strings.Cut(kv, "=")
		switch name {
		case "TMUX", "TMUX_PANE", "TERM", "COLORTERM":
			continue
		}
		out = append(out, kv)
	}
	return append(out, "TERM=xterm-256color", "COLORTERM=truecolor")
}

type ptyProcess struct {
	*os.File
	cmd    *exec.Cmd
	exited chan struct{}
	once   sync.Once
}

func (p *ptyProcess) Resize(cols, rows uint16) error {
	return pty.Setsize(p.File, &pty.Winsize{Cols: cols, Rows: rows})
}

// Close hangs up the client, as closing a terminal window would; tmux
// detaches it and the session stays. A client that ignores the hangup is
// killed.
func (p *ptyProcess) Close() error {
	p.once.Do(func() {
		_ = p.cmd.Process.Signal(syscall.SIGHUP)
		select {
		case <-p.exited:
		case <-time.After(2 * time.Second):
			_ = p.cmd.Process.Kill()
			<-p.exited
		}
		_ = p.File.Close()
	})
	return nil
}
