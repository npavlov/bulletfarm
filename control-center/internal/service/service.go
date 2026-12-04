// Package service installs the control center as a per-user service: a
// launchd LaunchAgent on macOS, a systemd --user unit on Linux.
//
// The work is split so that almost all of it is pure and tested without a
// service manager: Layout decides where files go, Render writes the unit
// file, the *Plan functions decide which commands to run, and the parse
// functions read the service manager's answers. Only Manager touches the
// file system, and it runs launchctl and systemctl through the Runner
// interface, which tests replace with a Fake.
package service

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Kind is the service manager a platform uses.
type Kind string

const (
	Launchd Kind = "launchd"
	Systemd Kind = "systemd"
)

// Names of the installed service. There is one control center per user.
const (
	// LaunchdLabel is the LaunchAgent label (and plist file name).
	LaunchdLabel = "io.github.npavlov.bulletfarm-cc"
	// SystemdUnit is the systemd user unit name.
	SystemdUnit = "bulletfarm-cc.service"
	// LogName is the log file name inside the log directory.
	LogName = "bulletfarm-cc.log"
)

// Layout is where the service's files live for one user.
type Layout struct {
	Kind Kind
	// Name is the launchd label or the systemd unit name.
	Name string
	// UnitPath is the plist or unit file.
	UnitPath string
	// LogPath receives the service's standard output and error.
	LogPath string
	// Domain is the launchd domain target, gui/<uid>; empty for systemd.
	Domain string
}

// Target is the launchd service target, gui/<uid>/<label>; for systemd it
// is the unit name.
func (l Layout) Target() string {
	if l.Kind == Launchd {
		return l.Domain + "/" + l.Name
	}
	return l.Name
}

// CannotRunError means the command could not be attempted at all: an
// unsupported platform, a missing service manager, or a refused request.
// The CLI maps it to exit status 2.
type CannotRunError struct{ Err error }

func (e *CannotRunError) Error() string { return e.Err.Error() }
func (e *CannotRunError) Unwrap() error { return e.Err }

func cannotRun(format string, a ...any) error {
	return &CannotRunError{Err: fmt.Errorf(format, a...)}
}

// IsCannotRun reports whether err is, or wraps, a CannotRunError.
func IsCannotRun(err error) bool {
	var c *CannotRunError
	return errors.As(err, &c)
}

// NewLayout decides the file locations for goos. home is the user's home
// directory and env reads XDG_CONFIG_HOME and XDG_STATE_HOME on Linux.
func NewLayout(goos string, uid int, home string, env func(string) string) (Layout, error) {
	if home == "" || !filepath.IsAbs(home) {
		return Layout{}, cannotRun("no usable home directory (%q)", home)
	}
	if env == nil {
		env = func(string) string { return "" }
	}
	switch goos {
	case "darwin":
		return Layout{
			Kind:     Launchd,
			Name:     LaunchdLabel,
			UnitPath: filepath.Join(home, "Library", "LaunchAgents", LaunchdLabel+".plist"),
			LogPath:  filepath.Join(home, "Library", "Logs", "bulletfarm", LogName),
			Domain:   fmt.Sprintf("gui/%d", uid),
		}, nil
	case "linux":
		config := xdgDir(env("XDG_CONFIG_HOME"), filepath.Join(home, ".config"))
		state := xdgDir(env("XDG_STATE_HOME"), filepath.Join(home, ".local", "state"))
		return Layout{
			Kind:     Systemd,
			Name:     SystemdUnit,
			UnitPath: filepath.Join(config, "systemd", "user", SystemdUnit),
			LogPath:  filepath.Join(state, "bulletfarm", LogName),
		}, nil
	default:
		return Layout{}, cannotRun("running as a service is supported on macOS (launchd) and Linux (systemd), not %s", goos)
	}
}

// xdgDir follows the XDG rule that a relative value is ignored.
func xdgDir(v, def string) string {
	if v != "" && filepath.IsAbs(v) {
		return v
	}
	return def
}

// Spec is what the service runs.
type Spec struct {
	// Program is the absolute path of the bulletfarm-cc binary.
	Program string
	// Args follow the program, e.g. serve -city /path -listen 127.0.0.1:7788.
	Args []string
	// WorkingDir is the directory the service starts in: the city.
	WorkingDir string
	// Env is the service's environment, in order. PATH must be present.
	Env []EnvVar
}

// EnvVar is one environment variable of the service.
type EnvVar struct{ Name, Value string }

// Argv is the program followed by its arguments.
func (s Spec) Argv() []string { return append([]string{s.Program}, s.Args...) }

// CapturedVars are copied from the installing user's environment into the
// unit when set. PATH is what lets the service find gc, bd, tmux and the
// harness CLIs; the rest keep gc and tmux pointed at the same places as in
// the user's shell.
var CapturedVars = []string{"PATH", "HOME", "LANG", "LC_ALL", "GC_HOME", "TMUX_TMPDIR"}

// CaptureEnv reads CapturedVars from env. PATH must be set.
func CaptureEnv(env func(string) string) ([]EnvVar, error) {
	var out []EnvVar
	for _, k := range CapturedVars {
		if v := env(k); v != "" {
			out = append(out, EnvVar{k, v})
		}
	}
	if len(out) == 0 || out[0].Name != "PATH" {
		return nil, cannotRun("PATH is empty: the service would not find gc, bd or tmux")
	}
	return out, nil
}

// TempRoots are the directories a binary must not be installed from: they
// are cleaned by the system, and `go run` builds into them.
func TempRoots(env func(string) string) []string {
	roots := []string{"/tmp", "/private/tmp", "/var/tmp", "/private/var/tmp",
		"/var/folders", "/private/var/folders", "/dev/shm", "/run/user"}
	if env != nil && env("TMPDIR") != "" {
		roots = append(roots, env("TMPDIR"))
	}
	return append(roots, os.TempDir())
}

// CheckProgram refuses a binary path that is relative or inside one of
// roots. resolved is the same path with symlinks evaluated ("" if unknown);
// both are checked.
func CheckProgram(path, resolved string, roots []string) error {
	if !filepath.IsAbs(path) {
		return cannotRun("binary path %q is not absolute", path)
	}
	for _, p := range []string{path, resolved} {
		if p == "" {
			continue
		}
		if strings.Contains(p, string(filepath.Separator)+"go-build") {
			return cannotRun("%s was built by `go run`; build it (make build) or install it, then run install from there", path)
		}
		for _, r := range roots {
			if r == "" {
				continue
			}
			r = filepath.Clean(r)
			if p == r || strings.HasPrefix(p, r+string(filepath.Separator)) {
				return cannotRun("%s is in a temporary directory (%s) that the system cleans; "+
					"move the binary somewhere permanent (e.g. ~/.local/bin) and run install from there", path, r)
			}
		}
	}
	return nil
}

// MissingTools returns the names in tools that are not executables on the
// colon-separated search path pathList.
func MissingTools(pathList string, tools []string) []string {
	var missing []string
	for _, t := range tools {
		if !onPath(pathList, t) {
			missing = append(missing, t)
		}
	}
	return missing
}

func onPath(pathList, name string) bool {
	for _, dir := range filepath.SplitList(pathList) {
		if dir == "" {
			continue
		}
		st, err := os.Stat(filepath.Join(dir, name))
		if err == nil && !st.IsDir() && st.Mode().Perm()&0o111 != 0 {
			return true
		}
	}
	return false
}
