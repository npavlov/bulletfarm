// Package server assembles the control center's HTTP surface: the
// generated API, the event stream, the web UI and the middleware around
// them.
package server

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"runtime/debug"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/mcpserver"
)

// Options are the parts the HTTP surface is built from.
type Options struct {
	BudgetChanged chan<- struct{}
	Source        livestate.Source
	Network       config.Config
	LogPath       string
	Pairings      *auth.Pairings
	Devices       DeviceDirectory
	Store         Pinger
	Broker        *events.Broker
	// UI serves everything outside /api/. Nil serves 404.
	UI     http.Handler
	Logger *slog.Logger
	// Authorizers decide who may connect. Empty means loopback only.
	Authorizers []auth.Authorizer
	// Terminal attaches the panel's browser terminal to a run's tmux
	// session. Nil runs tmux under a pseudo-terminal.
	Terminal TerminalAttacher
	// Console reads an agent's screen for the panel's read-only console. Nil
	// asks tmux.
	Console ConsoleOpener
	// Rig is the rig the service serves, chosen at start.
	Rig RigContext
}

// Handler returns the complete, authorised HTTP handler.
func Handler(o Options) http.Handler {
	log := o.Logger
	if log == nil {
		log = slog.Default()
	}
	authorizers := o.Authorizers
	if len(authorizers) == 0 {
		authorizers = []auth.Authorizer{auth.Loopback{}}
	}

	mux := http.NewServeMux()
	api := &api{budgetChanged: o.BudgetChanged, source: o.Source, store: o.Store, network: o.Network, logPath: o.LogPath, pairings: o.Pairings, devices: o.Devices, sessions: &auth.Sessions{},
		terminals: &terminalGrants{}, attach: o.Terminal, consoles: &consoleGrants{}, console: o.Console, readiness: newReadinessTracker(), rig: o.Rig,
		runChecks: newLiveCache[apigen.RunChecks](runChecksTTL), listChecks: newLiveCache[apigen.RunChecksList](listChecksTTL),
		runUpdates: newLiveCache[apigen.RunUpdateStatus](runChecksTTL)}
	if o.Source != nil {
		api.rigs = newRigListCache(o.Source.ListRigs)
	}
	if api.attach == nil {
		api.attach = attachTmux
	}
	if api.console == nil {
		api.console = openTmuxConsole
	}
	strict := apigen.NewStrictHandlerWithOptions(api, nil,
		apigen.StrictHTTPServerOptions{
			RequestErrorHandlerFunc: func(w http.ResponseWriter, r *http.Request, err error) {
				writeError(w, http.StatusBadRequest, "bad_request", err.Error())
			},
			ResponseErrorHandlerFunc: func(w http.ResponseWriter, r *http.Request, err error) {
				if r.Context().Err() != nil {
					return // the client went away
				}
				log.Error("request failed", "path", r.URL.Path, "err", err)
				writeError(w, http.StatusInternalServerError, "internal", "The request failed; see the control center log.")
			},
		})
	apigen.HandlerWithOptions(strict, apigen.StdHTTPServerOptions{
		BaseRouter: mux,
		ErrorHandlerFunc: func(w http.ResponseWriter, r *http.Request, err error) {
			writeError(w, http.StatusBadRequest, "bad_request", err.Error())
		},
	})
	mux.Handle("GET /api/v1/events", &events.Handler{Broker: o.Broker, Logger: log})
	mux.Handle("GET /api/v1/runs/{runId}/terminal/stream", api.streamRunTerminal(log))
	mux.Handle("GET /api/v1/agents/{agentId}/console/stream", api.streamAgentConsole(log))
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeError(w, http.StatusNotFound, "not_found", "No such API endpoint: "+r.Method+" "+r.URL.Path)
	})
	mux.Handle("/mcp", mcpserver.Handler(logRequests(log, wakeOnAction(o.Broker, mux)), log))
	if o.UI != nil {
		mux.Handle("/", o.UI)
	}

	var h http.Handler = http.NewCrossOriginProtection().Handler(guardTerminal(wakeOnAction(o.Broker, mux), log))
	if o.Pairings != nil {
		mux.HandleFunc("GET /pair", api.browserPairing)
		mux.HandleFunc("POST /pair", api.browserPairing)
		authorizers = append(authorizers, auth.Exchange{})
	}
	h = logRequests(log, h)
	h = auth.Middleware(log, authorizers...)(h)
	h = api.sessions.Track(h)
	h = pairingTransport(h)
	h = recoverPanics(log, h)
	return h
}

// wakeOnAction has live state read as soon as an API call that can change it
// ends, from the panel or through MCP, instead of at the poller's next turn.
func wakeOnAction(broker *events.Broker, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		next.ServeHTTP(w, r)
		switch r.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
			return
		}
		if broker != nil && strings.HasPrefix(r.URL.Path, "/api/v1/") {
			broker.Wake()
		}
	})
}

func writeError(w http.ResponseWriter, status int, code, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(apigen.Error{Error: code, Message: msg})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (s *statusRecorder) WriteHeader(code int) {
	if s.status == 0 {
		s.status = code
	}
	s.ResponseWriter.WriteHeader(code)
}

func (s *statusRecorder) Write(b []byte) (int, error) {
	if s.status == 0 {
		s.status = http.StatusOK
	}
	return s.ResponseWriter.Write(b)
}

// Unwrap lets http.ResponseController reach Flush and deadlines (SSE).
func (s *statusRecorder) Unwrap() http.ResponseWriter { return s.ResponseWriter }

func logRequests(log *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w}
		next.ServeHTTP(rec, r)
		id, _ := auth.FromContext(r.Context())
		level := slog.LevelDebug
		switch r.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
		default:
			level = slog.LevelInfo
		}
		log.Log(r.Context(), level, "http", "method", r.Method, "path", r.URL.Path, "status", rec.status,
			"principal", id.Principal, "auth_kind", id.Kind, "subject", id.Subject,
			"duration", time.Since(start), "remote", r.RemoteAddr)

	})
}

func recoverPanics(log *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if v := recover(); v != nil {
				if v == http.ErrAbortHandler {
					panic(v)
				}
				log.Error("panic in handler", "path", r.URL.Path, "panic", v, "stack", string(debug.Stack()))
				writeError(w, http.StatusInternalServerError, "internal", "The request failed; see the control center log.")
			}
		}()
		next.ServeHTTP(w, r)
	})
}

// listenNetwork keeps an IPv4 address on IPv4. Go's "tcp" turns 0.0.0.0 into
// a wildcard for IPv6 too, which would open LAN access beyond the IPv4
// interfaces the setting names: a global IPv6 address is not on the LAN.
func listenNetwork(addr string) string {
	if host, _, err := net.SplitHostPort(addr); err == nil {
		if ip, err := netip.ParseAddr(host); err == nil && ip.Is4() {
			return "tcp4"
		}
	}
	return "tcp"
}

// Serve listens on addr and serves h until ctx is cancelled, then shuts
// down gracefully, giving in-flight requests up to grace to finish. Long
// requests such as event streams see ctx cancelled and end first. ready, if
// non-nil, receives the bound address once listening.
func Serve(ctx context.Context, addr string, h http.Handler, grace time.Duration, log *slog.Logger, ready func(net.Addr)) error {
	ln, err := net.Listen(listenNetwork(addr), addr)
	if err != nil {
		return err
	}
	srv := &http.Server{
		Handler:           h,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       2 * time.Minute,
		// No WriteTimeout: event streams are long-lived; they set their
		// own per-write deadlines.
		BaseContext: func(net.Listener) context.Context { return ctx },
		ErrorLog:    slog.NewLogLogger(log.Handler(), slog.LevelWarn),
	}
	if ready != nil {
		ready(ln.Addr())
	}
	errc := make(chan error, 1)
	go func() { errc <- srv.Serve(ln) }()

	select {
	case err := <-errc:
		return err
	case <-ctx.Done():
	}
	shutdownCtx, cancel := context.WithTimeout(context.Background(), grace)
	defer cancel()
	err = srv.Shutdown(shutdownCtx)
	if serveErr := <-errc; serveErr != nil && !errors.Is(serveErr, http.ErrServerClosed) {
		return serveErr
	}
	return err
}
