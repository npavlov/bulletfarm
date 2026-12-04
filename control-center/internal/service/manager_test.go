package service

import (
	"context"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"
)

// newManager builds a Manager on a fake service manager, with its files in
// a temporary home.
func newManager(t *testing.T, goos string) (*Manager, *Fake) {
	t.Helper()
	l, err := NewLayout(goos, 501, t.TempDir(), nil)
	if err != nil {
		t.Fatal(err)
	}
	f := NewFake(l)
	return &Manager{Layout: l, Runner: f, Sleep: func(time.Duration) {}, Settle: 2 * time.Second}, f
}

func spec(city string) Spec {
	return Spec{
		Program:    "/opt/example/bin/bulletfarm-cc",
		Args:       []string{"serve", "-city", city, "-listen", "127.0.0.1:7788"},
		WorkingDir: city,
		Env:        []EnvVar{{"PATH", "/usr/bin:/bin"}},
	}
}

func TestInstallStatusUninstall(t *testing.T) {
	for _, goos := range []string{"darwin", "linux"} {
		t.Run(goos, func(t *testing.T) {
			ctx := context.Background()
			m, f := newManager(t, goos)

			st, err := m.Status(ctx)
			if err != nil || st.Installed || st.Loaded || st.Summary() != "not installed" {
				t.Fatalf("before: %+v %v", st, err)
			}

			res, err := m.Install(ctx, spec("/cities/one"))
			if err != nil || !res.Changed || !res.Status.Running || res.Status.PID == 0 {
				t.Fatalf("install: %+v %v", res, err)
			}
			if res.Status.CityDir != "/cities/one" || res.Status.URL != "http://127.0.0.1:7788" ||
				res.Status.Program != "/opt/example/bin/bulletfarm-cc" {
				t.Fatalf("status from the unit: %+v", res.Status)
			}
			if fi, err := os.Stat(m.Layout.UnitPath); err != nil || fi.Mode().Perm() != 0o644 {
				t.Fatalf("unit file: %v %v", fi, err)
			}
			if _, err := os.Stat(strings.TrimSuffix(m.Layout.LogPath, "/"+LogName)); err != nil {
				t.Fatalf("log dir: %v", err)
			}

			// Same spec again: nothing is touched.
			before := len(f.Calls())
			res, err = m.Install(ctx, spec("/cities/one"))
			if err != nil || res.Changed {
				t.Fatalf("reinstall: %+v %v", res, err)
			}
			for _, c := range f.Calls()[before:] {
				if !strings.Contains(c, " print ") && !strings.Contains(c, " show ") {
					t.Errorf("idempotent install ran %q", c)
				}
			}

			// Another city: the unit is replaced and the service restarted.
			pid := res.Status.PID
			before = len(f.Calls())
			res, err = m.Install(ctx, spec("/cities/two"))
			if err != nil || !res.Changed || res.Status.CityDir != "/cities/two" || res.Status.PID == pid {
				t.Fatalf("change city: %+v %v", res, err)
			}
			calls := strings.Join(f.Calls()[before:], "\n")
			if goos == "darwin" && !strings.Contains(calls, "launchctl bootout") {
				t.Errorf("launchd was not unloaded before the new unit:\n%s", calls)
			}

			removed, err := m.Uninstall(ctx)
			if err != nil || !removed || f.Loaded() {
				t.Fatalf("uninstall: %v %v loaded=%v", removed, err, f.Loaded())
			}
			if _, err := os.Stat(m.Layout.UnitPath); !os.IsNotExist(err) {
				t.Fatalf("unit file left: %v", err)
			}
			removed, err = m.Uninstall(ctx)
			if err != nil || removed {
				t.Fatalf("second uninstall: %v %v", removed, err)
			}
		})
	}
}

func TestInstallCrashingService(t *testing.T) {
	for _, goos := range []string{"darwin", "linux"} {
		m, f := newManager(t, goos)
		f.Crash = true
		res, err := m.Install(context.Background(), spec("/cities/one"))
		if err == nil || !strings.Contains(err.Error(), "not running") || !strings.Contains(err.Error(), m.Layout.LogPath) {
			t.Errorf("%s: %v", goos, err)
		}
		if !res.Changed || res.Status.Running || !res.Status.Installed {
			t.Errorf("%s: %+v", goos, res)
		}
	}
}

func TestInstallWaitsForSlowUnload(t *testing.T) {
	m, f := newManager(t, "darwin")
	ctx := context.Background()
	if _, err := m.Install(ctx, spec("/cities/one")); err != nil {
		t.Fatal(err)
	}
	f.LingerUnload = 3
	if _, err := m.Install(ctx, spec("/cities/two")); err != nil {
		t.Fatalf("slow unload: %v", err)
	}
}

func TestInstallRefusesWhatCannotBeRendered(t *testing.T) {
	m, f := newManager(t, "linux")
	s := spec("/cities/one")
	s.Env = nil
	if _, err := m.Install(context.Background(), s); err == nil {
		t.Fatal("installed without PATH")
	}
	if len(f.Calls()) != 0 {
		t.Fatalf("ran %q", f.Calls())
	}
}

func TestInstallStepFailure(t *testing.T) {
	m, f := newManager(t, "darwin")
	line := "launchctl bootstrap " + m.Layout.Domain + " " + m.Layout.UnitPath
	f.Fail[line] = Result{ExitCode: 5, Stderr: "Bootstrap failed: 5: Input/output error\n"}
	_, err := m.Install(context.Background(), spec("/cities/one"))
	if err == nil || !strings.Contains(err.Error(), "Input/output error") {
		t.Fatalf("%v", err)
	}
	n := 0
	for _, c := range f.Calls() {
		if c == line {
			n++
		}
	}
	if n != 2 {
		t.Fatalf("bootstrap ran %d times, want 2 (one retry)", n)
	}
}

func TestRestart(t *testing.T) {
	for _, goos := range []string{"darwin", "linux"} {
		ctx := context.Background()
		m, f := newManager(t, goos)
		if _, err := m.Restart(ctx); err == nil || !strings.Contains(err.Error(), "not installed") {
			t.Fatalf("%s: restart before install: %v", goos, err)
		}
		res, err := m.Install(ctx, spec("/cities/one"))
		if err != nil {
			t.Fatal(err)
		}
		st, err := m.Restart(ctx)
		if err != nil || !st.Running || st.PID == res.Status.PID {
			t.Fatalf("%s: restart: %+v %v", goos, st, err)
		}
		// Unloaded behind our back (e.g. a manual bootout): restart loads it.
		f.SetLoaded(false, false)
		if st, err := m.Restart(ctx); err != nil || !st.Running {
			t.Fatalf("%s: restart unloaded: %+v %v", goos, st, err)
		}
	}
}

func TestStatusCannotRun(t *testing.T) {
	m, f := newManager(t, "linux")
	f.Fail["systemctl --user show bulletfarm-cc.service --property=LoadState,ActiveState,SubState,MainPID,ExecMainStatus"] =
		Result{ExitCode: 1, Stderr: "Failed to connect to bus: No medium found\n"}
	if _, err := m.Status(context.Background()); !IsCannotRun(err) || !strings.Contains(err.Error(), "bus") {
		t.Fatalf("%v", err)
	}
}

func TestPlanForDryRun(t *testing.T) {
	m, _ := newManager(t, "darwin")
	ctx := context.Background()
	steps, err := m.Plan(ctx, true)
	if err != nil || len(steps) != 1 || steps[0].Argv[1] != "bootstrap" {
		t.Fatalf("%v %v", steps, err)
	}
	steps, err = m.Plan(ctx, false)
	if err != nil || len(steps) != 0 {
		t.Fatalf("uninstall of nothing: %v %v", steps, err)
	}
	if _, err := m.Install(ctx, spec("/c")); err != nil {
		t.Fatal(err)
	}
	steps, _ = m.Plan(ctx, false)
	want := []Step{{Argv: []string{"launchctl", "bootout", m.Layout.Target()}, WaitUnloaded: true}, {Remove: m.Layout.UnitPath}}
	if !reflect.DeepEqual(steps, want) {
		t.Fatalf("%+v", steps)
	}
}

func TestInstallEnablesOnlyADisabledLabel(t *testing.T) {
	ctx := context.Background()
	m, f := newManager(t, "darwin")
	if _, err := m.Install(ctx, spec("/c")); err != nil {
		t.Fatal(err)
	}
	for _, c := range f.Calls() {
		if strings.HasPrefix(c, "launchctl enable") {
			t.Fatalf("enabled a label that was not disabled: %q", f.Calls())
		}
	}
	if _, err := m.Uninstall(ctx); err != nil {
		t.Fatal(err)
	}
	f.SetDisabled(true)
	if res, err := m.Install(ctx, spec("/c")); err != nil || !res.Status.Running {
		t.Fatalf("disabled label: %+v %v", res, err)
	}
}
