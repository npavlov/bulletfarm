package service

import (
	"context"
	"errors"
	"flag"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

var update = flag.Bool("update", false, "rewrite the golden files in testdata")

// golden compares got with testdata/name, or rewrites it with -update.
func golden(t *testing.T, name string, got []byte) {
	t.Helper()
	path := filepath.Join("testdata", name)
	if *update {
		if err := os.WriteFile(path, got, 0o644); err != nil {
			t.Fatal(err)
		}
		return
	}
	want, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("%v (run go test ./internal/service -update to create it)", err)
	}
	if string(got) != string(want) {
		t.Errorf("%s differs from the golden file (go test ./internal/service -update rewrites it)\n--- got\n%s\n--- want\n%s", name, got, want)
	}
}

func env(m map[string]string) func(string) string { return func(k string) string { return m[k] } }

// The golden layouts use a fixed, invented home so the files are stable.
func fixedLayout(t *testing.T, goos string) Layout {
	t.Helper()
	l, err := NewLayout(goos, 501, "/home/example", nil)
	if err != nil {
		t.Fatal(err)
	}
	return l
}

func trickySpec() Spec {
	return Spec{
		Program: "/home/example/My Tools/bulletfarm-cc",
		Args: []string{"serve", "-city", "/home/example/cities/demo & co", "-listen", "127.0.0.1:7788",
			"-rig", `odd"rig'50%$HOME`, "-log-level", "info"},
		WorkingDir: "/home/example/cities/demo & co",
		Env: []EnvVar{
			{"PATH", "/home/example/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"},
			{"HOME", "/home/example"},
			{"LANG", "en_US.UTF-8"},
		},
	}
}

func TestNewLayout(t *testing.T) {
	mac := fixedLayout(t, "darwin")
	if mac.Kind != Launchd || mac.UnitPath != "/home/example/Library/LaunchAgents/"+LaunchdLabel+".plist" ||
		mac.LogPath != "/home/example/Library/Logs/bulletfarm/bulletfarm-cc.log" || mac.Target() != "gui/501/"+LaunchdLabel {
		t.Errorf("darwin %+v", mac)
	}
	linux := fixedLayout(t, "linux")
	if linux.Kind != Systemd || linux.UnitPath != "/home/example/.config/systemd/user/bulletfarm-cc.service" ||
		linux.LogPath != "/home/example/.local/state/bulletfarm/bulletfarm-cc.log" || linux.Target() != SystemdUnit {
		t.Errorf("linux %+v", linux)
	}
	xdg, _ := NewLayout("linux", 1000, "/home/example", env(map[string]string{
		"XDG_CONFIG_HOME": "/cfg", "XDG_STATE_HOME": "relative/is/ignored"}))
	if xdg.UnitPath != "/cfg/systemd/user/bulletfarm-cc.service" || xdg.LogPath != "/home/example/.local/state/bulletfarm/bulletfarm-cc.log" {
		t.Errorf("xdg %+v", xdg)
	}
	for _, bad := range []struct{ goos, home string }{{"windows", "/home/example"}, {"darwin", ""}, {"linux", "rel"}} {
		if _, err := NewLayout(bad.goos, 1, bad.home, nil); !IsCannotRun(err) {
			t.Errorf("%v: %v", bad, err)
		}
	}
}

func TestRenderGolden(t *testing.T) {
	for _, c := range []struct{ goos, file string }{{"darwin", "launchd.plist"}, {"linux", "systemd.service"}} {
		l := fixedLayout(t, c.goos)
		spec := trickySpec()
		got, err := Render(l, spec)
		if err != nil {
			t.Fatal(err)
		}
		golden(t, c.file, got)
		argv, err := ParseArgv(l.Kind, got)
		if err != nil {
			t.Fatal(err)
		}
		if !reflect.DeepEqual(argv, spec.Argv()) {
			t.Errorf("%s: round trip\n got %q\nwant %q", c.file, argv, spec.Argv())
		}
	}
}

func TestRenderRefuses(t *testing.T) {
	l := fixedLayout(t, "linux")
	for name, mutate := range map[string]func(*Spec){
		"newline":    func(s *Spec) { s.Args = append(s.Args, "a\nb") },
		"no program": func(s *Spec) { s.Program = "" },
		"no PATH":    func(s *Spec) { s.Env = s.Env[1:] },
		"bad name":   func(s *Spec) { s.Env = append(s.Env, EnvVar{"A=B", "x"}) },
	} {
		s := trickySpec()
		mutate(&s)
		if _, err := Render(l, s); err == nil {
			t.Errorf("%s: rendered", name)
		}
	}
}

func TestSplitSystemd(t *testing.T) {
	got, err := splitSystemd(`/bin/x "a b" plain "q\"uote" 100%% $$HOME ""`)
	want := []string{"/bin/x", "a b", "plain", `q"uote`, "100%", "$HOME", ""}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("%q %v", got, err)
	}
	if _, err := splitSystemd(`"open`); err == nil {
		t.Fatal("unterminated quote accepted")
	}
}

func TestPlansGolden(t *testing.T) {
	for _, goos := range []string{"darwin", "linux"} {
		l := fixedLayout(t, goos)
		var b strings.Builder
		section := func(title string, steps []Step) {
			b.WriteString("## " + title + "\n" + FormatPlan(steps) + "\n")
		}
		section("install, not loaded", InstallPlan(l, false, false))
		section("install, loaded", InstallPlan(l, true, false))
		section("install, disabled", InstallPlan(l, false, true))
		section("uninstall, loaded and installed", UninstallPlan(l, true, true))
		section("uninstall, installed only", UninstallPlan(l, false, true))
		section("uninstall, loaded only", UninstallPlan(l, true, false))
		section("uninstall, nothing", UninstallPlan(l, false, false))
		section("restart, loaded", RestartPlan(l, true, false))
		section("restart, not loaded", RestartPlan(l, false, false))
		section("restart, not loaded, disabled", RestartPlan(l, false, true))
		section("status", []Step{{Argv: StatusQuery(l)}})
		if q := DisabledQuery(l); q != nil {
			section("disabled", []Step{{Argv: q}})
		}
		golden(t, "plans-"+string(l.Kind)+".txt", []byte(b.String()))
	}
}

func readFixture(t *testing.T, name string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestParseLaunchctlPrint(t *testing.T) {
	s, ok := ParseLaunchctlPrint(Result{Stdout: readFixture(t, "launchctl-print-running.txt")})
	if !ok || !s.Loaded || !s.Running || s.PID != 81234 || s.State != "running" || s.LastExit != "(never exited)" {
		t.Errorf("running: %+v %v", s, ok)
	}
	s, ok = ParseLaunchctlPrint(Result{Stdout: readFixture(t, "launchctl-print-stopped.txt")})
	if !ok || !s.Loaded || s.Running || s.PID != 0 || s.State != "not running" || s.LastExit != "2" {
		t.Errorf("stopped: %+v %v", s, ok)
	}
	s, ok = ParseLaunchctlPrint(Result{ExitCode: 113, Stderr: "Could not find service \"x\" in domain for user gui: 501\n"})
	if !ok || s.Loaded {
		t.Errorf("not found: %+v %v", s, ok)
	}
	if _, ok := ParseLaunchctlPrint(Result{ExitCode: 1, Stderr: "Bad request.\n"}); ok {
		t.Error("an unknown failure was read as a state")
	}
}

func TestParseLaunchdDisabled(t *testing.T) {
	out := "\tdisabled services = {\n\t\t\"com.example.a\" => disabled\n\t\t\"com.example.b\" => enabled\n\t\t\"com.example.c\" => true\n\t}\n"
	for label, want := range map[string]bool{"com.example.a": true, "com.example.b": false, "com.example.c": true, "com.example": false} {
		if got := ParseLaunchdDisabled(out, label); got != want {
			t.Errorf("%s: %v", label, got)
		}
	}
}

func TestParseSystemctlShow(t *testing.T) {
	for _, c := range []struct {
		out             string
		loaded, running bool
		pid             int
		state           string
	}{
		{"LoadState=loaded\nActiveState=active\nSubState=running\nMainPID=777\nExecMainStatus=0\n", true, true, 777, "active/running"},
		{"LoadState=loaded\nActiveState=failed\nSubState=failed\nMainPID=0\nExecMainStatus=2\n", true, false, 0, "failed/failed"},
		{"LoadState=not-found\nActiveState=inactive\nSubState=dead\nMainPID=0\nExecMainStatus=0\n", false, false, 0, ""},
		{"LoadState=not-found\nActiveState=active\nSubState=running\nMainPID=9\nExecMainStatus=0\n", true, true, 9, "active/running"},
	} {
		s, ok := ParseSystemctlShow(Result{Stdout: c.out})
		if !ok || s.Loaded != c.loaded || s.Running != c.running || s.PID != c.pid || s.State != c.state {
			t.Errorf("%q: %+v", c.out, s)
		}
	}
	if _, ok := ParseSystemctlShow(Result{ExitCode: 1, Stderr: "Failed to connect to bus"}); ok {
		t.Error("a bus failure was read as a state")
	}
}

func TestCheckProgram(t *testing.T) {
	roots := []string{"/tmp", "/var/folders"}
	for path, ok := range map[string]bool{
		"/home/example/.local/bin/bulletfarm-cc":               true,
		"/tmpfiles/bulletfarm-cc":                              true,
		"/tmp/bulletfarm-cc":                                   false,
		"/var/folders/xy/T/go-build123/b001/exe/bulletfarm-cc": false,
		"/home/example/cache/go-build9/exe/bulletfarm-cc":      false,
		"bin/bulletfarm-cc":                                    false,
	} {
		err := CheckProgram(path, "", roots)
		if (err == nil) != ok {
			t.Errorf("%s: %v", path, err)
		}
		if err != nil && !IsCannotRun(err) {
			t.Errorf("%s: not a CannotRunError: %v", path, err)
		}
	}
	if err := CheckProgram("/home/example/bin/cc", "/tmp/x/cc", roots); err == nil {
		t.Error("a symlink into a temp dir was accepted")
	}
}

func TestCaptureEnv(t *testing.T) {
	got, err := CaptureEnv(env(map[string]string{"PATH": "/a:/b", "HOME": "/h", "GC_HOME": "/g", "SECRET": "no"}))
	want := []EnvVar{{"PATH", "/a:/b"}, {"HOME", "/h"}, {"GC_HOME", "/g"}}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Fatalf("%v %v", got, err)
	}
	if _, err := CaptureEnv(env(map[string]string{"HOME": "/h"})); !IsCannotRun(err) {
		t.Fatalf("no PATH: %v", err)
	}
}

func TestMissingTools(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "gc"), []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "bd"), []byte("not executable"), 0o644); err != nil {
		t.Fatal(err)
	}
	got := MissingTools("/nonexistent:"+dir, []string{"gc", "bd", "tmux"})
	if !reflect.DeepEqual(got, []string{"bd", "tmux"}) {
		t.Fatalf("%q", got)
	}
}

func TestURLAndFlagValue(t *testing.T) {
	for listen, want := range map[string]string{
		"127.0.0.1:7788": "http://127.0.0.1:7788", "0.0.0.0:80": "http://127.0.0.1:80",
		":9": "http://127.0.0.1:9", "[::1]:5": "http://[::1]:5", "nope": "",
	} {
		if got := URL(listen); got != want {
			t.Errorf("%s: %q", listen, got)
		}
	}
	args := []string{"serve", "-city", "/c", "--listen=1.2.3.4:5"}
	if flagValue(args, "city") != "/c" || flagValue(args, "listen") != "1.2.3.4:5" || flagValue(args, "rig") != "" {
		t.Fatal(args)
	}
}

func TestExecRunner(t *testing.T) {
	ctx := context.Background()
	r, err := Exec{}.Run(ctx, []string{"/bin/sh", "-c", "echo out; echo err >&2; exit 3"})
	if err != nil || r.ExitCode != 3 || r.Stdout != "out\n" || r.Stderr != "err\n" {
		t.Fatalf("%+v %v", r, err)
	}
	if _, err := (Exec{}).Run(ctx, []string{"bulletfarm-no-such-command"}); !IsCannotRun(err) {
		t.Fatalf("missing command: %v", err)
	}
	var c *CannotRunError
	if !errors.As(cannotRun("x"), &c) {
		t.Fatal("cannotRun")
	}
}
