package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/service"
)

// serviceHost is everything the service commands take from the machine, so
// tests can replace it.
type serviceHost struct {
	goos       string
	uid        int
	home       string
	getenv     func(string) string
	cwd        string
	executable func() (string, error)
	tempRoots  []string
	runner     service.Runner
	sleep      func(time.Duration)
	settle     time.Duration
}

func realServiceHost() serviceHost {
	home, _ := os.UserHomeDir()
	cwd, _ := os.Getwd()
	return serviceHost{
		goos:       runtime.GOOS,
		uid:        os.Getuid(),
		home:       home,
		getenv:     os.Getenv,
		cwd:        cwd,
		executable: os.Executable,
		tempRoots:  service.TempRoots(os.Getenv),
		runner:     service.Exec{},
	}
}

func serviceUsage(w io.Writer) {
	fmt.Fprint(w, `Run the control center as a per-user service (launchd on macOS, systemd --user on Linux).

Usage:
  bulletfarm-cc service install [-dry-run] [serve flags]
                                       install or update the service and start it;
                                       takes the serve flags (-city, -listen, ...)
  bulletfarm-cc service status [-json] show whether it is installed and running
  bulletfarm-cc service restart        restart it
  bulletfarm-cc service logs           print the path of its log file
  bulletfarm-cc service uninstall [-dry-run]
                                       stop it and remove it (the log is kept)

Install records the binary it is run from, the city and the flags, and the
PATH of the shell it is run in: run it again after moving the binary or
changing PATH. Exit status: 0 ok (for status: running), 1 failed (for status:
not running or not installed), 2 cannot run.
`)
}

func runService(args []string, host serviceHost, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		serviceUsage(stderr)
		return 2
	}
	sub, args := args[0], args[1:]
	if sub == "help" || sub == "-h" || sub == "-help" || sub == "--help" {
		serviceUsage(stdout)
		return 0
	}
	layout, err := service.NewLayout(host.goos, host.uid, host.home, host.getenv)
	if err != nil {
		fmt.Fprintln(stderr, "bulletfarm-cc service:", err)
		return 2
	}
	m := &service.Manager{Layout: layout, Runner: host.runner, Sleep: host.sleep, Settle: host.settle}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	switch sub {
	case "install":
		return serviceInstall(ctx, m, host, args, stdout, stderr)
	case "uninstall":
		return serviceUninstall(ctx, m, args, stdout, stderr)
	case "status":
		return serviceStatus(ctx, m, args, stdout, stderr)
	case "restart":
		return serviceRestart(ctx, m, args, stdout, stderr)
	case "logs":
		return serviceLogs(m, args, stdout, stderr)
	default:
		fmt.Fprintf(stderr, "unknown service command %q\n\n", sub)
		serviceUsage(stderr)
		return 2
	}
}

// exitFor maps an error to the exit status: 2 when nothing could be
// attempted, 1 when something failed.
func exitFor(err error, stderr io.Writer) int {
	fmt.Fprintln(stderr, "bulletfarm-cc service:", err)
	if service.IsCannotRun(err) {
		return 2
	}
	return 1
}

// takeBool removes -name, --name and -name=BOOL from args and reports its
// value, so a service flag can sit among the serve flags.
func takeBool(args []string, name string) ([]string, bool, error) {
	var rest []string
	val := false
	for _, a := range args {
		trimmed := strings.TrimPrefix(strings.TrimPrefix(a, "-"), "-")
		if a == trimmed || !strings.HasPrefix(trimmed, name) {
			rest = append(rest, a)
			continue
		}
		switch v := strings.TrimPrefix(trimmed, name); {
		case v == "":
			val = true
		case strings.HasPrefix(v, "="):
			b, err := strconv.ParseBool(v[1:])
			if err != nil {
				return nil, false, fmt.Errorf("-%s: %w", name, err)
			}
			val = b
		default:
			rest = append(rest, a)
		}
	}
	return rest, val, nil
}

func serviceFlags(name string, stderr io.Writer) *flag.FlagSet {
	fs := flag.NewFlagSet("bulletfarm-cc service "+name, flag.ContinueOnError)
	fs.SetOutput(stderr)
	return fs
}

func parseOnly(fs *flag.FlagSet, args []string, stderr io.Writer) (int, bool) {
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0, false
		}
		return 2, false
	}
	if fs.NArg() > 0 {
		fmt.Fprintf(stderr, "unexpected arguments: %s\n", strings.Join(fs.Args(), " "))
		return 2, false
	}
	return 0, true
}

// serviceSpec turns the install flags into what the service runs.
func serviceSpec(host serviceHost, args []string, stderr io.Writer) (service.Spec, error) {
	cfg, err := config.ParseAs("bulletfarm-cc service install", args, host.getenv, host.cwd, stderr)
	if err != nil {
		return service.Spec{}, err
	}
	if cfg.Dev {
		return service.Spec{}, &service.CannotRunError{Err: errors.New("a service does not run in dev mode (-dev needs a Vite dev server)")}
	}
	// The service starts in the city, so relative paths must be resolved
	// from where install was run.
	if cfg.DBPath, err = filepath.Abs(cfg.DBPath); err != nil {
		return service.Spec{}, err
	}
	if strings.ContainsRune(cfg.GCBinary, filepath.Separator) {
		if cfg.GCBinary, err = filepath.Abs(cfg.GCBinary); err != nil {
			return service.Spec{}, err
		}
	}
	exe, err := host.executable()
	if err != nil {
		return service.Spec{}, &service.CannotRunError{Err: fmt.Errorf("cannot find this binary's path: %w", err)}
	}
	if exe, err = filepath.Abs(exe); err != nil {
		return service.Spec{}, err
	}
	resolved, _ := filepath.EvalSymlinks(exe)
	if err := service.CheckProgram(exe, resolved, host.tempRoots); err != nil {
		return service.Spec{}, err
	}
	env, err := service.CaptureEnv(host.getenv)
	if err != nil {
		return service.Spec{}, err
	}
	return service.Spec{
		Program:    exe,
		Args:       append([]string{"serve"}, cfg.ServeArgs()...),
		WorkingDir: cfg.CityDir,
		Env:        env,
	}, nil
}

// toolWarnings names the tools the service will not find on its PATH.
func toolWarnings(spec service.Spec) []string {
	path := spec.Env[0].Value
	tools := []string{"bd", "tmux"}
	gc := "gc"
	for i, a := range spec.Args {
		if a == "-gc" && i+1 < len(spec.Args) {
			gc = spec.Args[i+1]
		}
	}
	var out []string
	if filepath.IsAbs(gc) {
		if st, err := os.Stat(gc); err != nil || st.IsDir() {
			out = append(out, gc)
		}
	} else {
		tools = append([]string{gc}, tools...)
	}
	return append(out, service.MissingTools(path, tools)...)
}

func serviceInstall(ctx context.Context, m *service.Manager, host serviceHost, args []string, stdout, stderr io.Writer) int {
	args, dryRun, err := takeBool(args, "dry-run")
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	spec, err := serviceSpec(host, args, stderr)
	if errors.Is(err, flag.ErrHelp) {
		return 0
	}
	if err != nil {
		fmt.Fprintln(stderr, "bulletfarm-cc service install:", err)
		return 2
	}
	if dryRun {
		unit, err := service.Render(m.Layout, spec)
		if err != nil {
			return exitFor(err, stderr)
		}
		steps, err := m.Plan(ctx, true)
		if err != nil {
			return exitFor(err, stderr)
		}
		fmt.Fprintf(stdout, "# would write %s\n%s\n# then run\n%s", m.Layout.UnitPath, unit, service.FormatPlan(steps))
		return 0
	}
	for _, t := range toolWarnings(spec) {
		fmt.Fprintf(stderr, "warning: %s is not on the PATH recorded for the service; install it or fix PATH, then run install again\n", t)
	}
	res, err := m.Install(ctx, spec)
	if err != nil {
		if res.Changed {
			printStatus(stdout, res.Status)
		}
		return exitFor(err, stderr)
	}
	if res.Changed {
		fmt.Fprintln(stdout, "installed and started")
	} else {
		fmt.Fprintln(stdout, "already installed and running; nothing changed")
	}
	printStatus(stdout, res.Status)
	return 0
}

func serviceUninstall(ctx context.Context, m *service.Manager, args []string, stdout, stderr io.Writer) int {
	fs := serviceFlags("uninstall", stderr)
	dryRun := fs.Bool("dry-run", false, "print what would be done and change nothing")
	if code, ok := parseOnly(fs, args, stderr); !ok {
		return code
	}
	if *dryRun {
		steps, err := m.Plan(ctx, false)
		if err != nil {
			return exitFor(err, stderr)
		}
		fmt.Fprint(stdout, service.FormatPlan(steps))
		return 0
	}
	removed, err := m.Uninstall(ctx)
	if err != nil {
		return exitFor(err, stderr)
	}
	if !removed {
		fmt.Fprintln(stdout, "not installed; nothing to do")
		return 0
	}
	fmt.Fprintf(stdout, "stopped and removed %s\nthe log is kept: %s\n", m.Layout.UnitPath, m.Layout.LogPath)
	return 0
}

func serviceStatus(ctx context.Context, m *service.Manager, args []string, stdout, stderr io.Writer) int {
	fs := serviceFlags("status", stderr)
	asJSON := fs.Bool("json", false, "print JSON")
	if code, ok := parseOnly(fs, args, stderr); !ok {
		return code
	}
	st, err := m.Status(ctx)
	if err != nil {
		return exitFor(err, stderr)
	}
	if *asJSON {
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		_ = enc.Encode(st)
	} else {
		printStatus(stdout, st)
	}
	if st.Installed && st.Running {
		return 0
	}
	return 1
}

func serviceRestart(ctx context.Context, m *service.Manager, args []string, stdout, stderr io.Writer) int {
	fs := serviceFlags("restart", stderr)
	if code, ok := parseOnly(fs, args, stderr); !ok {
		return code
	}
	st, err := m.Restart(ctx)
	if err != nil {
		if st.Installed {
			printStatus(stdout, st)
		}
		return exitFor(err, stderr)
	}
	fmt.Fprintln(stdout, "restarted")
	printStatus(stdout, st)
	return 0
}

func serviceLogs(m *service.Manager, args []string, stdout, stderr io.Writer) int {
	fs := serviceFlags("logs", stderr)
	if code, ok := parseOnly(fs, args, stderr); !ok {
		return code
	}
	fmt.Fprintln(stdout, m.Layout.LogPath)
	return 0
}

func printStatus(w io.Writer, st service.Status) {
	fmt.Fprintf(w, "service  %s\n", st.Summary())
	fmt.Fprintf(w, "manager  %s %s\n", st.Manager, st.Name)
	fmt.Fprintf(w, "unit     %s\n", st.UnitPath)
	if st.CityDir != "" {
		fmt.Fprintf(w, "city     %s\n", st.CityDir)
	}
	if st.URL != "" {
		fmt.Fprintf(w, "url      %s\n", st.URL)
	}
	fmt.Fprintf(w, "log      %s\n", st.LogPath)
}
