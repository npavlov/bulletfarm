package server

import (
	"log/slog"
	"net/http"

	"github.com/npavlov/bulletfarm/control-center/internal/auth"
)

// The terminal routes open a host tmux window, relay the run's tmux session or
// show an agent's console to the local panel. Even a paired administrator cannot use them from
// another device. Wrap the API mux so future generated
// handlers on this route inherit the peer check independently of token auth.
func guardTerminal(next http.Handler, log *slog.Logger) http.Handler {
	routes := http.NewServeMux()
	hostOnly := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := (auth.Loopback{}).Authorize(r); err != nil {
			log.Warn("remote terminal request refused", "peer", r.RemoteAddr)
			writeError(w, http.StatusForbidden, "local_terminal_only", "Open the terminal from the host machine.")
			return
		}
		next.ServeHTTP(w, r)
	})
	routes.Handle("/api/v1/runs/{runId}/terminal", hostOnly)
	routes.Handle("/api/v1/runs/{runId}/terminal/{action}", hostOnly)
	routes.Handle("/api/v1/agents/{agentId}/terminal", hostOnly)
	routes.Handle("/api/v1/agents/{agentId}/console", hostOnly)
	routes.Handle("/api/v1/agents/{agentId}/console/{action}", hostOnly)
	routes.Handle("/", next)
	return routes
}
