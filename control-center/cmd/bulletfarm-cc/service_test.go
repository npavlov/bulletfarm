package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/service"
)

// testHost is a macOS or Linux machine whose home, city and binary are in
// temporary directories, with a fake service manager.
func testHost(t *testing.T, goos string) (serviceHost, *service.Fake) {
	t.Helper()
	home := t.TempDir()
	city := filepath.Join(home, "city")
	bin := filepath.Join(home, "bin")
	for _, d := range []string{city, bin} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(city, "city.toml"), []byte("[workspace]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, tool := range []string{"gc", "bd"} { // tmux is missing on purpose
		if err := os.WriteFile(filepath.Join(bin, tool), []byte("#!/bin/sh\n"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	exe := filepath.Join(bin, "bulletfarm-cc")
	envs := map[string]string{"PATH": bin + ":/usr/bin", "HOME": home, "BULLETFARM_CC_LOG_LEVEL": "debug"}
	layout, err := service.NewLayout(goos, 501, home, nil)
	if err != nil {
		t.Fatal(err)
	}
	f := service.NewFake(layout)
	return serviceHost{
		goos:       goos,
		uid:        501,
		home:       home,
		getenv:     func(k string) string { return envs[k] },
		cwd:        city,
		executable: func() (string, error) { return exe, nil },
		tempRoots:  []string{"/nonexistent-temp"},
		runner:     f,
		sleep:      func(time.Duration) {},
		settle:     2 * time.Second,
	}, f
}

func svc(host serviceHost, args ...string) (int, string, string) {
	var out, errb bytes.Buffer
	code := runService(args, host, &out, &errb)
	return code, out.String(), errb.String()
}

func TestServiceLifecycle(t *testing.T) {
	for _, goos := range []string{"darwin", "linux"} {
		t.Run(goos, func(t *testing.T) {
			host, f := testHost(t, goos)

			if code, out, _ := svc(host, "status"); code != 1 || !strings.Contains(out, "not installed") {
				t.Fatalf("status before: %d %q", code, out)
			}
			code, out, errs := svc(host, "install", "-listen", "127.0.0.1:7799")
			if code != 0 || !strings.Contains(out, "installed and started") || !strings.Contains(out, "http://127.0.0.1:7799") {
				t.Fatalf("install: %d %q %q", code, out, errs)
			}
			if !strings.Contains(errs, "tmux is not on the PATH") || strings.Contains(errs, "gc is not") {
				t.Errorf("tool warnings: %q", errs)
			}
			unit, err := os.ReadFile(mustLayout(t, host).UnitPath)
			if err != nil {
				t.Fatal(err)
			}
			for _, want := range []string{host.cwd, "-log-level", "debug", host.getenv("PATH"), "serve"} {
				if !strings.Contains(string(unit), want) {
					t.Errorf("unit lacks %q:\n%s", want, unit)
				}
			}

			if code, out, _ := svc(host, "install", "-listen", "127.0.0.1:7799"); code != 0 || !strings.Contains(out, "nothing changed") {
				t.Fatalf("reinstall: %d %q", code, out)
			}

			code, out, _ = svc(host, "status", "-json")
			var st service.Status
			if code != 0 || json.Unmarshal([]byte(out), &st) != nil || !st.Running || st.PID == 0 || st.CityDir != host.cwd {
				t.Fatalf("status json: %d %q", code, out)
			}
			if code, out, _ := svc(host, "logs"); code != 0 || strings.TrimSpace(out) != st.LogPath {
				t.Fatalf("logs: %d %q", code, out)
			}
			if code, out, _ := svc(host, "restart"); code != 0 || !strings.Contains(out, "restarted") {
				t.Fatalf("restart: %d %q", code, out)
			}
			if code, out, _ := svc(host, "uninstall", "-dry-run"); code != 0 || !strings.Contains(out, "rm -f") {
				t.Fatalf("uninstall dry run: %d %q", code, out)
			}
			if code, out, _ := svc(host, "uninstall"); code != 0 || !strings.Contains(out, "removed") {
				t.Fatalf("uninstall: %d %q", code, out)
			}
			if code, out, _ := svc(host, "uninstall"); code != 0 || !strings.Contains(out, "nothing to do") {
				t.Fatalf("uninstall again: %d %q", code, out)
			}
			if f.Loaded() {
				t.Fatal("still loaded")
			}
		})
	}
}

func mustLayout(t *testing.T, host serviceHost) service.Layout {
	t.Helper()
	l, err := service.NewLayout(host.goos, host.uid, host.home, host.getenv)
	if err != nil {
		t.Fatal(err)
	}
	return l
}

func TestServiceInstallDryRunChangesNothing(t *testing.T) {
	host, f := testHost(t, "darwin")
	code, out, errs := svc(host, "install", "--dry-run")
	if code != 0 || !strings.Contains(out, "<key>ProgramArguments</key>") || !strings.Contains(out, "launchctl bootstrap") {
		t.Fatalf("%d %q %q", code, out, errs)
	}
	if _, err := os.Stat(mustLayout(t, host).UnitPath); !os.IsNotExist(err) {
		t.Fatalf("dry run wrote the unit: %v", err)
	}
	for _, c := range f.Calls() {
		if !strings.Contains(c, " print ") && !strings.Contains(c, " print-disabled ") {
			t.Errorf("dry run ran %q", c)
		}
	}
}

func TestServiceInstallRefuses(t *testing.T) {
	for name, c := range map[string]struct {
		mutate func(*serviceHost)
		args   []string
		want   string
	}{
		"temp binary": {func(h *serviceHost) { h.tempRoots = []string{h.home} }, nil, "temporary directory"},
		"go run": {func(h *serviceHost) {
			h.executable = func() (string, error) { return "/x/go-build1/b001/exe/bulletfarm-cc", nil }
		}, nil, "go run"},
		"no PATH": {func(h *serviceHost) {
			old := h.getenv
			h.getenv = func(k string) string {
				if k == "PATH" {
					return ""
				}
				return old(k)
			}
		}, nil, "PATH is empty"},
		"dev mode":    {nil, []string{"-dev"}, "dev mode"},
		"bad flag":    {nil, []string{"-nope"}, "not defined"},
		"no city":     {func(h *serviceHost) { h.cwd = h.home }, nil, "no Gas City"},
		"unsupported": {func(h *serviceHost) { h.goos = "plan9" }, nil, "not plan9"},
	} {
		host, f := testHost(t, "darwin")
		if c.mutate != nil {
			c.mutate(&host)
		}
		code, _, errs := svc(host, append([]string{"install"}, c.args...)...)
		if code != 2 || !strings.Contains(errs, c.want) {
			t.Errorf("%s: %d %q", name, code, errs)
		}
		if len(f.Calls()) != 0 {
			t.Errorf("%s: ran %q", name, f.Calls())
		}
	}
}

func TestServiceInstallNotRunning(t *testing.T) {
	host, f := testHost(t, "linux")
	f.Crash = true
	code, out, errs := svc(host, "install")
	if code != 1 || !strings.Contains(errs, "not running") || !strings.Contains(out, "installed, not running") {
		t.Fatalf("%d %q %q", code, out, errs)
	}
	if code, _, _ := svc(host, "status"); code != 1 {
		t.Fatalf("status of a stopped service: %d", code)
	}
}

func TestServiceUsage(t *testing.T) {
	host, _ := testHost(t, "darwin")
	if code, _, errs := svc(host); code != 2 || !strings.Contains(errs, "service install") {
		t.Fatalf("%d %q", code, errs)
	}
	if code, out, _ := svc(host, "help"); code != 0 || !strings.Contains(out, "uninstall") {
		t.Fatalf("%d %q", code, out)
	}
	if code, _, errs := svc(host, "frobnicate"); code != 2 || !strings.Contains(errs, "unknown service command") {
		t.Fatalf("%d %q", code, errs)
	}
	if code, _, _ := svc(host, "status", "extra"); code != 2 {
		t.Fatalf("stray argument: %d", code)
	}
}

func TestTakeBool(t *testing.T) {
	for _, c := range []struct {
		in   []string
		rest []string
		val  bool
	}{
		{[]string{"-city", "x", "-dry-run"}, []string{"-city", "x"}, true},
		{[]string{"--dry-run=false", "-listen", ":1"}, []string{"-listen", ":1"}, false},
		{[]string{"-dry-runner"}, []string{"-dry-runner"}, false},
		{[]string{"dry-run"}, []string{"dry-run"}, false},
	} {
		rest, val, err := takeBool(c.in, "dry-run")
		if err != nil || val != c.val || strings.Join(rest, " ") != strings.Join(c.rest, " ") {
			t.Errorf("%q: %q %v %v", c.in, rest, val, err)
		}
	}
	if _, _, err := takeBool([]string{"-dry-run=maybe"}, "dry-run"); err == nil {
		t.Error("bad bool accepted")
	}
}
