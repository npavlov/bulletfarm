package service

import (
	"strconv"
	"strings"
)

// Step is one action of a plan: a command, or removing a file.
type Step struct {
	// Argv is the command to run. Empty when the step removes a file.
	Argv []string `json:"argv,omitempty"`
	// Remove is a file to delete; a missing file is not an error.
	Remove string `json:"remove,omitempty"`
	// MayFail marks a command whose failure is expected and ignored, such
	// as stopping a service that is not running.
	MayFail bool `json:"mayFail,omitempty"`
	// Retry runs a failed command once more after a short pause. launchd
	// can refuse a bootstrap for a moment after a bootout.
	Retry bool `json:"retry,omitempty"`
	// WaitUnloaded waits, after the command, until the service manager no
	// longer has the service loaded.
	WaitUnloaded bool `json:"waitUnloaded,omitempty"`
}

// String renders the step as a shell-like line, for dry runs and logs.
func (s Step) String() string {
	var line string
	if s.Remove != "" {
		line = "rm -f " + shellQuote(s.Remove)
	} else {
		q := make([]string, len(s.Argv))
		for i, a := range s.Argv {
			q[i] = shellQuote(a)
		}
		line = strings.Join(q, " ")
	}
	var notes []string
	if s.MayFail {
		notes = append(notes, "may fail")
	}
	if s.Retry {
		notes = append(notes, "retried once")
	}
	if s.WaitUnloaded {
		notes = append(notes, "then wait until unloaded")
	}
	if len(notes) > 0 {
		line += "    # " + strings.Join(notes, ", ")
	}
	return line
}

// FormatPlan renders a plan one step per line.
func FormatPlan(steps []Step) string {
	var b strings.Builder
	for _, s := range steps {
		b.WriteString(s.String())
		b.WriteByte('\n')
	}
	return b.String()
}

func shellQuote(s string) string {
	if s != "" && !strings.ContainsAny(s, " \t\n'\"\\$`;&|<>()*?[]{}!#~") {
		return s
	}
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

func launchctl(args ...string) []string { return append([]string{"launchctl"}, args...) }
func systemctl(args ...string) []string {
	return append([]string{"systemctl", "--user"}, args...)
}

// InstallPlan loads a freshly written unit file. loaded says whether the
// service manager has the service loaded now; launchd must unload the old
// definition before it reads the new one. disabled says whether launchd
// has the label disabled (`launchctl disable`), which blocks a bootstrap.
func InstallPlan(l Layout, loaded, disabled bool) []Step {
	switch l.Kind {
	case Launchd:
		var steps []Step
		if loaded {
			steps = append(steps, Step{Argv: launchctl("bootout", l.Target()), WaitUnloaded: true})
		}
		return append(steps, launchdLoad(l, disabled)...)
	case Systemd:
		return []Step{
			{Argv: systemctl("daemon-reload")},
			{Argv: systemctl("enable", l.Name)},
			// restart starts a stopped unit and applies a changed one.
			{Argv: systemctl("restart", l.Name)},
		}
	}
	return nil
}

// launchdLoad bootstraps the unit. A label someone disabled is enabled
// first, since installing is a request to run it. enable is not run
// otherwise: it leaves a permanent entry in launchd's override database
// that uninstall could not take away.
func launchdLoad(l Layout, disabled bool) []Step {
	var steps []Step
	if disabled {
		steps = append(steps, Step{Argv: launchctl("enable", l.Target())})
	}
	return append(steps, Step{Argv: launchctl("bootstrap", l.Domain, l.UnitPath), Retry: true})
}

// DisabledQuery lists launchd's disabled labels; nil for systemd, where a
// disabled unit only means it does not start at login.
func DisabledQuery(l Layout) []string {
	if l.Kind == Launchd {
		return launchctl("print-disabled", l.Domain)
	}
	return nil
}

// ParseLaunchdDisabled reports whether label is disabled in the output of
// `launchctl print-disabled`. Older macOS writes true/false instead of
// disabled/enabled.
func ParseLaunchdDisabled(out, label string) bool {
	quoted := `"` + label + `"`
	for _, line := range strings.Split(out, "\n") {
		k, v, ok := strings.Cut(strings.TrimSpace(line), " => ")
		if ok && k == quoted {
			v = strings.TrimSpace(v)
			return v == "disabled" || v == "true"
		}
	}
	return false
}

// UninstallPlan stops the service and removes its unit file. The log file
// is kept.
func UninstallPlan(l Layout, loaded, installed bool) []Step {
	var steps []Step
	switch l.Kind {
	case Launchd:
		if loaded {
			steps = append(steps, Step{Argv: launchctl("bootout", l.Target()), WaitUnloaded: true})
		}
		if installed {
			steps = append(steps, Step{Remove: l.UnitPath})
		}
	case Systemd:
		if loaded {
			steps = append(steps, Step{Argv: systemctl("stop", l.Name), MayFail: true})
		}
		if installed {
			// disable needs the unit file to find the links it made.
			steps = append(steps,
				Step{Argv: systemctl("disable", l.Name), MayFail: true},
				Step{Remove: l.UnitPath},
			)
		}
		if loaded || installed {
			steps = append(steps,
				Step{Argv: systemctl("daemon-reload")},
				Step{Argv: systemctl("reset-failed", l.Name), MayFail: true},
			)
		}
	}
	return steps
}

// RestartPlan restarts an installed service, loading it first when it is
// not loaded.
func RestartPlan(l Layout, loaded, disabled bool) []Step {
	switch l.Kind {
	case Launchd:
		if loaded {
			return []Step{{Argv: launchctl("kickstart", "-k", l.Target())}}
		}
		return launchdLoad(l, disabled)
	case Systemd:
		return []Step{
			{Argv: systemctl("daemon-reload")},
			{Argv: systemctl("restart", l.Name)},
		}
	}
	return nil
}

// StatusQuery is the read-only command that reports the service's state.
func StatusQuery(l Layout) []string {
	if l.Kind == Launchd {
		return launchctl("print", l.Target())
	}
	return systemctl("show", l.Name, "--property=LoadState,ActiveState,SubState,MainPID,ExecMainStatus")
}

// launchdNotFound is launchctl's exit status for an unknown service.
const launchdNotFound = 113

// ManagerState is what the service manager says about the service.
type ManagerState struct {
	Loaded  bool
	Running bool
	PID     int
	// State is the manager's own word: launchd's state, or systemd's
	// ActiveState/SubState.
	State string
	// LastExit is the last exit status as the manager reports it.
	LastExit string
}

// ParseLaunchctlPrint reads `launchctl print gui/<uid>/<label>`. Only the
// service's own top-level properties are read; nested blocks reuse names.
func ParseLaunchctlPrint(r Result) (ManagerState, bool) {
	if r.ExitCode == launchdNotFound || strings.Contains(r.Stderr+r.Stdout, "Could not find service") {
		return ManagerState{}, true
	}
	if r.ExitCode != 0 {
		return ManagerState{}, false
	}
	s := ManagerState{Loaded: true}
	for _, line := range strings.Split(r.Stdout, "\n") {
		if !strings.HasPrefix(line, "\t") || strings.HasPrefix(line, "\t\t") {
			continue
		}
		k, v, ok := strings.Cut(strings.TrimSpace(line), " = ")
		if !ok {
			continue
		}
		switch k {
		case "state":
			s.State = v
		case "pid":
			s.PID, _ = strconv.Atoi(v)
		case "last exit code":
			s.LastExit = v
		}
	}
	s.Running = s.State == "running" && s.PID > 0
	return s, true
}

// ParseSystemctlShow reads `systemctl --user show <unit> --property=...`.
func ParseSystemctlShow(r Result) (ManagerState, bool) {
	if r.ExitCode != 0 {
		return ManagerState{}, false
	}
	props := map[string]string{}
	for _, line := range strings.Split(r.Stdout, "\n") {
		if k, v, ok := strings.Cut(strings.TrimSpace(line), "="); ok {
			props[k] = v
		}
	}
	if props["LoadState"] == "" {
		return ManagerState{}, false
	}
	// A unit whose file was deleted is "not-found" but may still run.
	active := props["ActiveState"]
	s := ManagerState{Loaded: props["LoadState"] == "loaded" || (active != "" && active != "inactive")}
	if !s.Loaded {
		return s, true
	}
	s.PID, _ = strconv.Atoi(props["MainPID"])
	s.State = active
	if sub := props["SubState"]; sub != "" {
		s.State += "/" + sub
	}
	s.LastExit = props["ExecMainStatus"]
	s.Running = active == "active" && s.PID > 0
	return s, true
}
