// Command bulletfarm-cc is the Bullet Farm control center: one binary that
// serves the web UI, the HTTP API and the live event stream, reading live
// state from Gas City and keeping derived data in SQLite.
//
// Usage:
//
//	bulletfarm-cc [serve] [flags]   run the service (the default)
//	bulletfarm-cc service ...       install, inspect or remove it as a per-user service
//	bulletfarm-cc version [-json]   print the build version
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"syscall"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/discovery"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/server"
	"github.com/npavlov/bulletfarm/control-center/internal/service"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
	"github.com/npavlov/bulletfarm/control-center/internal/version"
	"github.com/npavlov/bulletfarm/control-center/internal/webui"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	cmd := "serve"
	if len(args) > 0 && len(args[0]) > 0 && args[0][0] != '-' {
		cmd, args = args[0], args[1:]
	}
	switch cmd {
	case "serve":
		return serve(args, stderr)
	case "agents":
		return agentAction(args, stdout, stderr)
	case "inspect":
		return inspect(args, stdout, stderr)
	case "finish-budget-step":
		return finishBudgetStep(args, stderr)
	case "check-receipt":
		return checkReceipt(args, stderr)
	case "db":
		return runDB(args, stdout, stderr)
	case "service":
		return runService(args, realServiceHost(), stdout, stderr)
	case "version":
		return printVersion(args, stdout, stderr)
	case "help":
		usage(stdout)
		return 0
	default:
		fmt.Fprintf(stderr, "unknown command %q\n\n", cmd)
		usage(stderr)
		return 2
	}
}

func usage(w io.Writer) {
	fmt.Fprint(w, `Bullet Farm control center.

Usage:
  bulletfarm-cc [serve] [flags]   run the service (default)
  bulletfarm-cc service <cmd>     install, status, restart, logs or uninstall
                                  the per-user service (service help for more)
  bulletfarm-cc db --db PATH      backup DESTINATION or reset derived data
  bulletfarm-cc version [-json]   print the build version
  bulletfarm-cc serve -h          list the serve flags
`)
}

func printVersion(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("bulletfarm-cc version", flag.ContinueOnError)
	fs.SetOutput(stderr)
	asJSON := fs.Bool("json", false, "print JSON")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	info := version.Get()
	if *asJSON {
		_ = json.NewEncoder(stdout).Encode(info)
		return 0
	}
	fmt.Fprintln(stdout, info.String())
	return 0
}

func serve(args []string, stderr io.Writer) int {
	cwd, _ := os.Getwd()
	cfg, err := config.Parse(args, os.Getenv, cwd, stderr)
	if errors.Is(err, flag.ErrHelp) {
		return 0
	}
	if err != nil {
		fmt.Fprintln(stderr, "bulletfarm-cc:", err)
		return 2
	}
	log := newLogger(cfg, stderr)
	slog.SetDefault(log)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	if err := serveWith(ctx, cfg, log); err != nil {
		log.Error("control center stopped", "err", err)
		return 1
	}
	log.Info("control center stopped")
	return 0
}

func serveWith(ctx context.Context, cfg config.Config, log *slog.Logger) error {
	log.Info("starting", "version", version.Get().Version, "city", cfg.CityDir, "listen", cfg.Listen, "dev", cfg.Dev)
	if !cfg.ListenIsLoopback() {
		log.Warn("listening beyond loopback; requests from other machines require a paired-device token",
			"listen", cfg.Listen)
	}

	st, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return err
	}
	defer func() {
		if err := st.Close(); err != nil {
			log.Warn("closing store", "err", err)
		}
	}()
	log.Info("store open", "path", st.Path)

	source := &livestate.Client{
		Runner:    gcexec.Exec{Binary: cfg.GCBinary, CityDir: cfg.CityDir, Logger: log},
		CityDir:   cfg.CityDir,
		Rig:       cfg.Rig,
		Settings:  st,
		Attempts:  st,
		Installed: livestate.InstalledCLI(cfg.CityDir, cfg.GCBinary),
	}
	if v, err := source.GCVersion(ctx); err != nil {
		// Not fatal: the UI shows the failure through /health and the
		// event stream, and recovers when gc comes back.
		log.Warn("gc is not available", "err", err)
	} else {
		log.Info("gc found", "version", v)
	}
	rig := server.RigContext{Name: source.Rig, Selection: apigen.RigSelectionConfigured}
	if source.Rig == "" {
		rig.Selection = apigen.RigSelectionNone
		if sole, err := source.SoleRig(ctx); err != nil {
			log.Warn("cannot list rigs; runs show without their metadata until -rig is set", "err", err)
		} else if sole != "" {
			source.Rig = sole
			rig = server.RigContext{Name: sole, Selection: apigen.RigSelectionSole}
			log.Info("rig selected", "rig", sole, "reason", "the city has one project rig")
		} else {
			log.Warn("no single project rig; pass -rig to show run types, sources and status")
		}
	}

	budgetChanged := make(chan struct{}, 1)
	var stopHistory func()
	defer func() {
		if stopHistory != nil {
			stopHistory()
		}
	}()

	broker := events.NewBroker(0)
	defer broker.Close()
	poller := &events.Poller{Source: source, Broker: broker, Interval: cfg.PollInterval, Logger: log,
		Changes: &events.GCLog{Path: filepath.Join(cfg.CityDir, ".gc", "events.jsonl")}}
	pollCtx, stopPoll := context.WithCancel(ctx)
	pollDone := make(chan struct{})
	go func() { defer close(pollDone); poller.Run(pollCtx) }()
	defer func() { stopPoll(); <-pollDone }()

	var ui http.Handler
	if cfg.Dev {
		ui, err = webui.DevProxy(cfg.ViteURL(), log)
		if err != nil {
			return err
		}
		log.Info("dev mode: proxying the UI", "vite", cfg.ViteURL())
	} else {
		ui = webui.Static(webui.Dist())
	}

	logPath := ""
	if home, err := os.UserHomeDir(); err == nil {
		if layout, err := service.NewLayout(runtime.GOOS, os.Getuid(), home, os.Getenv); err == nil {
			logPath = layout.LogPath
		}
	}
	h := server.Handler(server.Options{BudgetChanged: budgetChanged, Network: cfg, LogPath: logPath, Source: source, Store: st, Devices: st, Broker: broker, UI: ui, Logger: log,
		Authorizers: []auth.Authorizer{auth.Loopback{}, auth.Device{Store: st}},
		Pairings:    &auth.Pairings{Devices: st},
		Rig:         rig,
	})
	var stopDiscovery, unpublish func()
	defer func() {
		if stopDiscovery != nil {
			stopDiscovery()
		}
		if unpublish != nil {
			unpublish()
		}
	}()
	return server.Serve(ctx, cfg.Listen, h, cfg.ShutdownTimeout, log, func(a net.Addr) {
		if cfg.HasBudgets() {
			if err := cfg.SaveBudgetDatabase(); err != nil {
				log.Error("Could not publish the accounting database for budget checks", "err", err)
			}
		}
		stopHistory = startHistoryImport(ctx, st, source, cfg, budgetChanged, log)
		if err := markPreviewRestart(cfg.CityDir); err != nil {
			log.Error("could not notify running previews of service restart", "err", err)
		}
		if !cfg.ListenIsLoopback() {
			stopDiscovery = discovery.Advertise(ctx, a, log)
		}
		var err error
		if unpublish, err = publishAddress(cfg.CityDir, a); err != nil {
			log.Error("could not record the service address in the city; CLI verbs cannot find this control center", "err", err)
		}
		log.Info("listening", "url", "http://"+a.String())
	})
}

func newLogger(cfg config.Config, w io.Writer) *slog.Logger {
	opts := &slog.HandlerOptions{Level: cfg.LogLevel}
	if cfg.LogFormat == "json" {
		return slog.New(slog.NewJSONHandler(w, opts))
	}
	return slog.New(slog.NewTextHandler(w, opts))
}
