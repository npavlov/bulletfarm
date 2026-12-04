package service

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io/fs"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/config"
)

// Manager installs, inspects and removes the service. It is the only part
// of the package with side effects: it writes the unit file and runs the
// plans through Runner.
type Manager struct {
	Layout Layout
	Runner Runner
	// Sleep pauses between polls; nil means time.Sleep.
	Sleep func(time.Duration)
	// Settle bounds how long a start waits for the service to run, and how
	// long launchd gets to unload it. Zero means 20 seconds: launchd does
	// not respawn a job within ThrottleInterval (10 s) of its last start,
	// so a restart right after an install takes that long.
	Settle time.Duration
}

// Status is the service as the CLI, the panel and MCP report it.
type Status struct {
	Manager   Kind   `json:"manager"`
	Name      string `json:"name"`
	Installed bool   `json:"installed"`
	Loaded    bool   `json:"loaded"`
	Running   bool   `json:"running"`
	PID       int    `json:"pid,omitempty"`
	State     string `json:"state,omitempty"`
	LastExit  string `json:"lastExit,omitempty"`
	UnitPath  string `json:"unitPath"`
	LogPath   string `json:"logPath"`
	// Program and Args are what the installed unit runs.
	Program string   `json:"program,omitempty"`
	Args    []string `json:"args,omitempty"`
	// CityDir and Listen are read from Args.
	CityDir string `json:"cityDir,omitempty"`
	Listen  string `json:"listen,omitempty"`
	URL     string `json:"url,omitempty"`
}

// Summary is a one-line description of the state.
func (s Status) Summary() string {
	switch {
	case !s.Installed && !s.Loaded:
		return "not installed"
	case !s.Installed:
		return "unit file missing, but still loaded (" + s.State + "); run uninstall"
	case !s.Loaded:
		return "installed, not loaded"
	case s.Running:
		return fmt.Sprintf("running, pid %d", s.PID)
	default:
		msg := "installed, not running"
		if s.State != "" {
			msg += " (" + s.State
			if s.LastExit != "" {
				msg += ", last exit " + s.LastExit
			}
			msg += ")"
		}
		return msg
	}
}

// URL is where a browser on this machine reaches a service listening on
// listen.
func URL(listen string) string {
	host, port, err := net.SplitHostPort(listen)
	if err != nil {
		return ""
	}
	if host == "" || host == "0.0.0.0" || host == "::" {
		host = "127.0.0.1"
	}
	return "http://" + net.JoinHostPort(host, port)
}

func (m *Manager) sleep(d time.Duration) {
	if m.Sleep != nil {
		m.Sleep(d)
		return
	}
	time.Sleep(d)
}

func (m *Manager) settle() time.Duration {
	if m.Settle > 0 {
		return m.Settle
	}
	return 20 * time.Second
}

const pollEvery = 250 * time.Millisecond

// state asks the service manager about the service.
func (m *Manager) state(ctx context.Context) (ManagerState, error) {
	argv := StatusQuery(m.Layout)
	r, err := m.Runner.Run(ctx, argv)
	if err != nil {
		return ManagerState{}, err
	}
	parse := ParseSystemctlShow
	if m.Layout.Kind == Launchd {
		parse = ParseLaunchctlPrint
	}
	s, ok := parse(r)
	if !ok {
		return ManagerState{}, cannotRun("%s: exit status %d: %s", strings.Join(argv, " "), r.ExitCode, firstLine(r.Stderr))
	}
	return s, nil
}

// disabled asks launchd whether the label is disabled. It is never true
// for systemd.
func (m *Manager) disabled(ctx context.Context) (bool, error) {
	argv := DisabledQuery(m.Layout)
	if argv == nil {
		return false, nil
	}
	r, err := m.Runner.Run(ctx, argv)
	if err != nil {
		return false, err
	}
	if r.ExitCode != 0 {
		return false, cannotRun("%s: exit status %d: %s", strings.Join(argv, " "), r.ExitCode, firstLine(r.Stderr))
	}
	return ParseLaunchdDisabled(r.Stdout, m.Layout.Name), nil
}

// Status reports the installed unit and what the service manager says.
func (m *Manager) Status(ctx context.Context) (Status, error) {
	l := m.Layout
	st := Status{Manager: l.Kind, Name: l.Name, UnitPath: l.UnitPath, LogPath: l.LogPath}
	data, err := os.ReadFile(l.UnitPath)
	switch {
	case err == nil:
		st.Installed = true
		if argv, err := ParseArgv(l.Kind, data); err == nil && len(argv) > 0 {
			st.Program, st.Args = argv[0], argv[1:]
			st.CityDir, st.Listen = flagValue(st.Args, "city"), flagValue(st.Args, "listen")
			if st.Listen == "city" {
				addr, err := (config.Config{CityDir: st.CityDir}).NextListen()
				if err != nil {
					return st, err
				}
				st.Listen = addr
			}
			st.URL = URL(st.Listen)
		}
	case !errors.Is(err, fs.ErrNotExist):
		return st, fmt.Errorf("reading %s: %w", l.UnitPath, err)
	}
	ms, err := m.state(ctx)
	if err != nil {
		return st, err
	}
	st.Loaded, st.Running, st.PID, st.State, st.LastExit = ms.Loaded, ms.Running, ms.PID, ms.State, ms.LastExit
	return st, nil
}

// flagValue finds -name VALUE, --name VALUE or -name=VALUE in args.
func flagValue(args []string, name string) string {
	for i, a := range args {
		a = strings.TrimPrefix(strings.TrimPrefix(a, "-"), "-")
		if a == name && i+1 < len(args) {
			return args[i+1]
		}
		if v, ok := strings.CutPrefix(a, name+"="); ok {
			return v
		}
	}
	return ""
}

// InstallResult says what Install did.
type InstallResult struct {
	// Changed is false when the same unit was already installed and running.
	Changed bool
	Status  Status
}

// Install writes the unit for spec and (re)starts the service. Running it
// again with the same spec changes nothing; with a different spec it
// replaces the unit and restarts the service. The log directory is
// created; the log file itself is the service manager's.
func (m *Manager) Install(ctx context.Context, spec Spec) (InstallResult, error) {
	content, err := Render(m.Layout, spec)
	if err != nil {
		return InstallResult{}, err
	}
	before, err := m.Status(ctx)
	if err != nil {
		return InstallResult{}, err
	}
	old, _ := os.ReadFile(m.Layout.UnitPath)
	if before.Installed && before.Running && bytes.Equal(old, content) {
		return InstallResult{Changed: false, Status: before}, nil
	}
	if err := os.MkdirAll(filepath.Dir(m.Layout.LogPath), 0o755); err != nil {
		return InstallResult{}, err
	}
	if err := writeAtomic(m.Layout.UnitPath, content); err != nil {
		return InstallResult{}, err
	}
	disabled, err := m.disabled(ctx)
	if err != nil {
		return InstallResult{}, err
	}
	if err := m.apply(ctx, InstallPlan(m.Layout, before.Loaded, disabled)); err != nil {
		return InstallResult{Changed: true}, err
	}
	st, err := m.waitRunning(ctx)
	return InstallResult{Changed: true, Status: st}, err
}

// Uninstall stops the service and removes its unit. It reports whether
// there was anything to remove; uninstalling twice is not an error.
func (m *Manager) Uninstall(ctx context.Context) (bool, error) {
	st, err := m.Status(ctx)
	if err != nil {
		return false, err
	}
	if !st.Installed && !st.Loaded {
		return false, nil
	}
	return true, m.apply(ctx, UninstallPlan(m.Layout, st.Loaded, st.Installed))
}

// Restart restarts an installed service and waits for it to run.
func (m *Manager) Restart(ctx context.Context) (Status, error) {
	st, err := m.Status(ctx)
	if err != nil {
		return st, err
	}
	if !st.Installed {
		return st, errors.New("the service is not installed: run `bulletfarm-cc service install` first")
	}
	disabled, err := m.disabled(ctx)
	if err != nil {
		return st, err
	}
	if err := m.apply(ctx, RestartPlan(m.Layout, st.Loaded, disabled)); err != nil {
		return st, err
	}
	return m.waitRunning(ctx)
}

// Plan returns what Install or Uninstall would run now, for dry runs.
func (m *Manager) Plan(ctx context.Context, install bool) ([]Step, error) {
	st, err := m.Status(ctx)
	if err != nil {
		return nil, err
	}
	if install {
		disabled, err := m.disabled(ctx)
		if err != nil {
			return nil, err
		}
		return InstallPlan(m.Layout, st.Loaded, disabled), nil
	}
	return UninstallPlan(m.Layout, st.Loaded, st.Installed), nil
}

func (m *Manager) apply(ctx context.Context, steps []Step) error {
	for _, s := range steps {
		if s.Remove != "" {
			if err := os.Remove(s.Remove); err != nil && !errors.Is(err, fs.ErrNotExist) {
				return err
			}
			continue
		}
		r, err := m.Runner.Run(ctx, s.Argv)
		if err == nil && r.ExitCode != 0 && s.Retry {
			m.sleep(time.Second)
			r, err = m.Runner.Run(ctx, s.Argv)
		}
		if err != nil {
			return err
		}
		if r.ExitCode != 0 && !s.MayFail {
			return fmt.Errorf("%s: exit status %d: %s", strings.Join(s.Argv, " "), r.ExitCode, firstLine(r.Stderr+r.Stdout))
		}
		if s.WaitUnloaded {
			if err := m.waitUnloaded(ctx); err != nil {
				return err
			}
		}
	}
	return nil
}

func (m *Manager) waitUnloaded(ctx context.Context) error {
	for waited := time.Duration(0); ; waited += pollEvery {
		ms, err := m.state(ctx)
		if err != nil {
			return err
		}
		if !ms.Loaded {
			return nil
		}
		if waited >= m.settle() {
			return fmt.Errorf("%s is still loaded after %s", m.Layout.Name, m.settle())
		}
		m.sleep(pollEvery)
	}
}

// waitRunning polls until the service runs, then makes sure it stays up
// for a moment: a service that exits at once (a taken port, a missing
// city) is restarted by the manager and would otherwise look healthy.
func (m *Manager) waitRunning(ctx context.Context) (Status, error) {
	const stable = 4 // consecutive running polls, one second in all
	seen, pid := 0, 0
	for waited := time.Duration(0); ; waited += pollEvery {
		st, err := m.Status(ctx)
		if err != nil {
			return st, err
		}
		if st.Running && (seen == 0 || st.PID == pid) {
			seen++
		} else if st.Running {
			seen = 1 // restarted in between
		} else {
			seen = 0
		}
		pid = st.PID
		if seen >= stable {
			return st, nil
		}
		if waited >= m.settle() {
			return st, fmt.Errorf("the service is installed but not running (%s); see %s", st.Summary(), m.Layout.LogPath)
		}
		m.sleep(pollEvery)
	}
}

func writeAtomic(path string, data []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, "."+filepath.Base(path)+".*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Chmod(0o644); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

func firstLine(s string) string {
	s = strings.TrimSpace(s)
	if i := strings.IndexByte(s, '\n'); i >= 0 {
		s = s[:i]
	}
	return s
}
