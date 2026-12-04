package config

import (
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func mapEnv(m map[string]string) Env { return func(k string) string { return m[k] } }

func newCity(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "city.toml"), []byte("[workspace]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	return dir
}

func TestDefaultsFindCityUpward(t *testing.T) {
	city := newCity(t)
	sub := filepath.Join(city, "rigs", "app")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	c, err := Parse(nil, mapEnv(nil), sub, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	real, _ := filepath.EvalSymlinks(city)
	got, _ := filepath.EvalSymlinks(c.CityDir)
	if got != real {
		t.Fatalf("city %q, want %q", c.CityDir, city)
	}
	if c.Listen != DefaultListen || !c.ListenIsLoopback() || c.GCBinary != "gc" || c.PollInterval != 5*time.Second {
		t.Fatalf("defaults %+v", c)
	}
	if c.DBPath != filepath.Join(c.CityDir, ".bulletfarm", "control-center.db") {
		t.Fatalf("db %q", c.DBPath)
	}
	if c.ViteURL() != "http://127.0.0.1:5173" || c.LogLevel != slog.LevelInfo {
		t.Fatalf("vite %q level %v", c.ViteURL(), c.LogLevel)
	}
}

func TestFlagsBeatEnv(t *testing.T) {
	city := newCity(t)
	env := mapEnv(map[string]string{
		"BULLETFARM_CITY":         "/does/not/exist",
		"BULLETFARM_CC_LISTEN":    "0.0.0.0:9000",
		"BULLETFARM_CC_VITE_PORT": "6000",
		"BULLETFARM_CC_LOG_LEVEL": "debug",
	})
	c, err := Parse([]string{"-city", city, "-listen", "127.0.0.1:0", "-dev"}, env, "", io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != "127.0.0.1:0" || !c.Dev || c.VitePort != 6000 || c.LogLevel != slog.LevelDebug {
		t.Fatalf("%+v", c)
	}
}

func TestInvalid(t *testing.T) {
	city := newCity(t)
	for name, args := range map[string][]string{
		"listen":   {"-listen", "nope"},
		"format":   {"-log-format", "xml"},
		"level":    {"-log-level", "loud"},
		"poll":     {"-poll-interval", "1ms"},
		"port":     {"-vite-port", "0"},
		"extra":    {"stray"},
		"no city":  {"-city", filepath.Join(city, "missing")},
		"bad flag": {"-nope"},
	} {
		if _, err := Parse(append([]string{"-city", city}, args...), mapEnv(nil), "", io.Discard); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestNoCity(t *testing.T) {
	if _, err := Parse(nil, mapEnv(nil), t.TempDir(), io.Discard); err == nil {
		t.Fatal("found a city in an empty temp dir")
	}
}

func TestListenIsLoopback(t *testing.T) {
	for addr, want := range map[string]bool{
		"127.0.0.1:1": true, "[::1]:1": true, "localhost:1": true,
		"0.0.0.0:1": false, ":1": false, "192.168.1.2:1": false,
	} {
		if got := (Config{Listen: addr}).ListenIsLoopback(); got != want {
			t.Errorf("%s: %v", addr, got)
		}
	}
}

func TestServeArgsRoundTrip(t *testing.T) {
	city := newCity(t)
	for name, args := range map[string][]string{
		"defaults": {"-city", city},
		"all": {"-city", city, "-listen", "0.0.0.0:9000", "-rig", "app", "-gc", "/opt/gc",
			"-db", "/var/lib/cc.db", "-poll-interval", "2s", "-shutdown-timeout", "3s",
			"-log-level", "debug", "-log-format", "json"},
		"dev": {"-city", city, "-dev", "-vite-port", "6000"},
	} {
		want, err := Parse(args, mapEnv(nil), "", io.Discard)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		// The environment must not matter once the flags are written out
		// (the Vite port is left out: it only matters with -dev).
		noisy := mapEnv(map[string]string{
			"BULLETFARM_CITY": "/elsewhere", "BULLETFARM_CC_LISTEN": "127.0.0.1:1", "BULLETFARM_GC": "/bin/false",
			"BULLETFARM_CC_DB": "/elsewhere.db", "BULLETFARM_CC_POLL_INTERVAL": "1m",
			"BULLETFARM_CC_LOG_LEVEL": "error", "BULLETFARM_CC_LOG_FORMAT": "json",
		})
		got, err := Parse(want.ServeArgs(), noisy, "", io.Discard)
		if err != nil {
			t.Fatalf("%s: %v (args %q)", name, err, want.ServeArgs())
		}
		if got != want {
			t.Errorf("%s: round trip\n got %+v\nwant %+v\nargs %q", name, got, want, want.ServeArgs())
		}
	}
}
