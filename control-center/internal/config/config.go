// Package config reads the control center's settings from flags, with
// environment variables as defaults. A flag always wins over its variable.
package config

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// Config is everything the serve command needs.
type Config struct {
	Listen          string
	CityDir         string
	Rig             string
	GCBinary        string
	DBPath          string
	PollInterval    time.Duration
	ShutdownTimeout time.Duration
	Dev             bool
	VitePort        int
	LogLevel        slog.Level
	LogFormat       string
}

// DefaultListen keeps the service on this machine unless told otherwise.
const DefaultListen = "127.0.0.1:7788"

// Env is how the environment is read (os.Getenv in production).
type Env func(string) string

// Parse reads args (without the program and subcommand names). cwd is
// where the city search starts when neither -city nor an environment
// variable names one.
func Parse(args []string, env Env, cwd string, stderr io.Writer) (Config, error) {
	if env == nil {
		env = os.Getenv
	}
	fs := flag.NewFlagSet("bulletfarm-cc serve", flag.ContinueOnError)
	fs.SetOutput(stderr)

	var c Config
	var logLevel string
	fs.StringVar(&c.Listen, "listen", envOr(env, "BULLETFARM_CC_LISTEN", DefaultListen),
		"address to listen on; requests from other machines are refused until device pairing exists (env BULLETFARM_CC_LISTEN)")
	fs.StringVar(&c.CityDir, "city", env("BULLETFARM_CITY"),
		"Gas City directory; default: search upward from the working directory for city.toml (env BULLETFARM_CITY)")
	fs.StringVar(&c.Rig, "rig", env("BULLETFARM_RIG"),
		"rig whose bead store holds the runs; default: let gc decide (env BULLETFARM_RIG)")
	fs.StringVar(&c.GCBinary, "gc", envOr(env, "BULLETFARM_GC", "gc"), "gc executable (env BULLETFARM_GC)")
	fs.StringVar(&c.DBPath, "db", env("BULLETFARM_CC_DB"),
		"SQLite database file; default: <city>/.bulletfarm/control-center.db (env BULLETFARM_CC_DB)")
	fs.DurationVar(&c.PollInterval, "poll-interval", envDuration(env, "BULLETFARM_CC_POLL_INTERVAL", 5*time.Second),
		"how often live state is read for the event stream (env BULLETFARM_CC_POLL_INTERVAL)")
	fs.DurationVar(&c.ShutdownTimeout, "shutdown-timeout", 10*time.Second, "how long in-flight requests get on shutdown")
	fs.BoolVar(&c.Dev, "dev", envBool(env, "BULLETFARM_CC_DEV"), "serve the UI from the Vite dev server instead of the embedded build (env BULLETFARM_CC_DEV)")
	fs.IntVar(&c.VitePort, "vite-port", envInt(env, "BULLETFARM_CC_VITE_PORT", 5173), "Vite dev server port on 127.0.0.1, used with -dev (env BULLETFARM_CC_VITE_PORT)")
	fs.StringVar(&logLevel, "log-level", envOr(env, "BULLETFARM_CC_LOG_LEVEL", "info"), "debug, info, warn or error (env BULLETFARM_CC_LOG_LEVEL)")
	fs.StringVar(&c.LogFormat, "log-format", envOr(env, "BULLETFARM_CC_LOG_FORMAT", "text"), "text or json (env BULLETFARM_CC_LOG_FORMAT)")

	if err := fs.Parse(args); err != nil {
		return Config{}, err
	}
	if fs.NArg() > 0 {
		return Config{}, fmt.Errorf("unexpected arguments: %s", strings.Join(fs.Args(), " "))
	}
	if err := c.LogLevel.UnmarshalText([]byte(logLevel)); err != nil {
		return Config{}, fmt.Errorf("-log-level: %w", err)
	}
	if c.LogFormat != "text" && c.LogFormat != "json" {
		return Config{}, fmt.Errorf("-log-format must be text or json, not %q", c.LogFormat)
	}
	if _, _, err := net.SplitHostPort(c.Listen); err != nil {
		return Config{}, fmt.Errorf("-listen %q: %w", c.Listen, err)
	}
	if c.PollInterval < 500*time.Millisecond {
		return Config{}, fmt.Errorf("-poll-interval must be at least 500ms, not %s", c.PollInterval)
	}
	if c.VitePort <= 0 || c.VitePort > 65535 {
		return Config{}, fmt.Errorf("-vite-port %d is not a port", c.VitePort)
	}

	if c.CityDir == "" {
		found, err := FindCity(cwd)
		if err != nil {
			return Config{}, err
		}
		c.CityDir = found
	}
	abs, err := filepath.Abs(c.CityDir)
	if err != nil {
		return Config{}, err
	}
	c.CityDir = abs
	if st, err := os.Stat(c.CityDir); err != nil || !st.IsDir() {
		return Config{}, fmt.Errorf("city directory %s does not exist", c.CityDir)
	}
	if c.DBPath == "" {
		c.DBPath = filepath.Join(c.CityDir, ".bulletfarm", "control-center.db")
	}
	return c, nil
}

// ListenIsLoopback reports whether the listen address only accepts local
// connections.
func (c Config) ListenIsLoopback() bool {
	host, _, err := net.SplitHostPort(c.Listen)
	if err != nil {
		return false
	}
	if host == "localhost" {
		return true
	}
	addr, err := netip.ParseAddr(host)
	return err == nil && addr.IsLoopback()
}

// ViteURL is the dev server the UI is proxied to in dev mode.
func (c Config) ViteURL() string {
	return "http://127.0.0.1:" + strconv.Itoa(c.VitePort)
}

// ErrNoCity is returned when no city directory can be found.
var ErrNoCity = errors.New("no Gas City found: pass -city <dir> or set BULLETFARM_CITY (searched upward for city.toml or .gc/)")

// FindCity walks up from dir to the first directory holding city.toml or
// a .gc directory — the same markers gc itself looks for.
func FindCity(dir string) (string, error) {
	if dir == "" {
		return "", ErrNoCity
	}
	dir, err := filepath.Abs(dir)
	if err != nil {
		return "", err
	}
	for {
		if fileExists(filepath.Join(dir, "city.toml")) || dirExists(filepath.Join(dir, ".gc")) {
			return dir, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", ErrNoCity
		}
		dir = parent
	}
}

func fileExists(p string) bool {
	st, err := os.Stat(p)
	return err == nil && !st.IsDir()
}

func dirExists(p string) bool {
	st, err := os.Stat(p)
	return err == nil && st.IsDir()
}

func envOr(env Env, key, def string) string {
	if v := env(key); v != "" {
		return v
	}
	return def
}

func envDuration(env Env, key string, def time.Duration) time.Duration {
	if d, err := time.ParseDuration(env(key)); err == nil {
		return d
	}
	return def
}

func envInt(env Env, key string, def int) int {
	if n, err := strconv.Atoi(env(key)); err == nil {
		return n
	}
	return def
}

func envBool(env Env, key string) bool {
	b, _ := strconv.ParseBool(env(key))
	return b
}
