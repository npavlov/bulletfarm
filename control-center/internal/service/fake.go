package service

import (
	"context"
	"fmt"
	"os"
	"strings"
	"sync"
)

// Fake is an in-memory service manager for tests: it answers the launchctl
// or systemctl commands this package issues and keeps the service's state,
// so tests never touch the real launchd or systemd.
type Fake struct {
	mu     sync.Mutex
	layout Layout
	calls  []string

	loaded, running, enabled bool
	disabled                 bool
	pid                      int
	nextPID                  int

	// Crash makes the service exit right after every start.
	Crash bool
	// Fail answers a command line (space-joined argv) with this result
	// instead of simulating it.
	Fail map[string]Result
	// LingerUnload keeps the service loaded for this many status queries
	// after a launchd bootout, like a slow shutdown.
	LingerUnload int
	linger       int
}

// NewFake simulates the service manager of l with nothing installed.
func NewFake(l Layout) *Fake {
	return &Fake{layout: l, nextPID: 4242, Fail: map[string]Result{}}
}

// Calls returns the command lines run so far.
func (f *Fake) Calls() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.calls...)
}

// Loaded and Running report the simulated state.
func (f *Fake) Loaded() bool  { f.mu.Lock(); defer f.mu.Unlock(); return f.loaded }
func (f *Fake) Running() bool { f.mu.Lock(); defer f.mu.Unlock(); return f.running }

// SetDisabled marks the launchd label disabled, as `launchctl disable` does.
func (f *Fake) SetDisabled(d bool) { f.mu.Lock(); defer f.mu.Unlock(); f.disabled = d }

// SetLoaded puts the service in a state directly, as if it was loaded
// before the test started.
func (f *Fake) SetLoaded(loaded, running bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.loaded, f.running = loaded, running
	if running {
		f.pid = f.nextPID
		f.nextPID++
	}
}

// Run implements Runner.
func (f *Fake) Run(ctx context.Context, argv []string) (Result, error) {
	if err := ctx.Err(); err != nil {
		return Result{}, err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	line := strings.Join(argv, " ")
	f.calls = append(f.calls, line)
	if r, ok := f.Fail[line]; ok {
		return r, nil
	}
	if f.layout.Kind == Launchd {
		return f.launchctl(argv)
	}
	return f.systemctl(argv)
}

func (f *Fake) start() {
	f.running = !f.Crash
	f.pid = 0
	if f.running {
		f.pid = f.nextPID
		f.nextPID++
	}
}

func (f *Fake) launchctl(argv []string) (Result, error) {
	if len(argv) < 2 || argv[0] != "launchctl" {
		return Result{}, fmt.Errorf("fake launchd: unexpected %q", argv)
	}
	target := f.layout.Target()
	notFound := Result{ExitCode: launchdNotFound, Stderr: "Could not find service \"" + f.layout.Name + "\" in domain for user gui: 501\n"}
	switch {
	case argv[1] == "print" && len(argv) == 3 && argv[2] == target:
		if !f.loaded {
			return notFound, nil
		}
		if f.linger > 0 {
			f.linger--
			if f.linger == 0 {
				f.loaded = false
			}
		}
		state, pid := "not running", ""
		if f.running {
			state, pid = "running", fmt.Sprintf("\tpid = %d\n", f.pid)
		}
		out := target + " = {\n\tactive count = 1\n\tpath = " + f.layout.UnitPath + "\n\ttype = LaunchAgent\n" +
			"\tstate = " + state + "\n\n\tprogram = /x\n" + pid + "\tlast exit code = 0\n" +
			"\tendpoints = {\n\t\tstate = active\n\t\tpid = 1\n\t}\n}\n"
		return Result{Stdout: out}, nil
	case argv[1] == "enable" && len(argv) == 3 && argv[2] == target:
		f.disabled = false
		return Result{}, nil
	case argv[1] == "print-disabled" && len(argv) == 3 && argv[2] == f.layout.Domain:
		state := "enabled"
		if f.disabled {
			state = "disabled"
		}
		return Result{Stdout: "\tdisabled services = {\n\t\t\"com.example.other\" => disabled\n\t\t\"" +
			f.layout.Name + "\" => " + state + "\n\t}\n"}, nil
	case argv[1] == "bootstrap" && len(argv) == 4 && argv[2] == f.layout.Domain:
		if f.disabled {
			return Result{ExitCode: 5, Stderr: "Bootstrap failed: 5: Input/output error\n"}, nil
		}
		if f.loaded {
			return Result{ExitCode: 5, Stderr: "Bootstrap failed: 5: Input/output error\n"}, nil
		}
		if _, err := os.Stat(argv[3]); err != nil {
			return Result{ExitCode: 2, Stderr: "Bootstrap failed: 2: No such file or directory\n"}, nil
		}
		f.loaded = true
		f.start()
		return Result{}, nil
	case argv[1] == "bootout" && len(argv) == 3 && argv[2] == target:
		if !f.loaded {
			return Result{ExitCode: 3, Stderr: "Boot-out failed: 3: No such process\n"}, nil
		}
		f.running, f.pid = false, 0
		if f.LingerUnload > 0 {
			f.linger = f.LingerUnload
		} else {
			f.loaded = false
		}
		return Result{}, nil
	case argv[1] == "kickstart" && len(argv) == 4 && argv[2] == "-k" && argv[3] == target:
		if !f.loaded {
			return notFound, nil
		}
		f.start()
		return Result{}, nil
	}
	return Result{}, fmt.Errorf("fake launchd: unexpected %q", argv)
}

func (f *Fake) systemctl(argv []string) (Result, error) {
	if len(argv) < 3 || argv[0] != "systemctl" || argv[1] != "--user" {
		return Result{}, fmt.Errorf("fake systemd: unexpected %q", argv)
	}
	verb, rest := argv[2], argv[3:]
	unitFile := func() bool { _, err := os.Stat(f.layout.UnitPath); return err == nil }
	switch {
	case verb == "daemon-reload" && len(rest) == 0:
		f.loaded = unitFile() || f.running
		return Result{}, nil
	case verb == "show" && len(rest) == 2 && rest[0] == f.layout.Name:
		load := "not-found"
		if f.loaded {
			load = "loaded"
		}
		active, sub := "inactive", "dead"
		if f.running {
			active, sub = "active", "running"
		} else if f.Crash && f.loaded {
			active, sub = "failed", "failed"
		}
		return Result{Stdout: fmt.Sprintf("LoadState=%s\nActiveState=%s\nSubState=%s\nMainPID=%d\nExecMainStatus=0\n",
			load, active, sub, f.pid)}, nil
	case len(rest) == 1 && rest[0] == f.layout.Name:
		switch verb {
		case "enable", "disable":
			if !unitFile() {
				return Result{ExitCode: 1, Stderr: "Failed to " + verb + " unit: Unit file " + f.layout.Name + " does not exist.\n"}, nil
			}
			f.enabled = verb == "enable"
			return Result{}, nil
		case "restart":
			if !f.loaded {
				return Result{ExitCode: 5, Stderr: "Failed to restart " + f.layout.Name + ": Unit " + f.layout.Name + " not found.\n"}, nil
			}
			f.start()
			return Result{}, nil
		case "stop":
			f.running, f.pid = false, 0
			return Result{}, nil
		case "reset-failed":
			return Result{}, nil
		}
	}
	return Result{}, fmt.Errorf("fake systemd: unexpected %q", argv)
}
