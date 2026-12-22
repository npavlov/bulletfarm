package server

import (
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/auth"
)

func TestTerminalRouteRequiresLocalPeer(t *testing.T) {
	h := guardTerminal(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) }), slog.Default())
	for _, tc := range []struct {
		peer, host, path string
		want             int
	}{
		{"127.0.0.1:3001", "localhost", "/api/v1/runs/demo/terminal", 204},
		{"[::1]:3001", "[::1]", "/api/v1/runs/demo/terminal", 204},
		{"192.0.2.2:3001", "localhost", "/api/v1/runs/demo/terminal", 403},
		{"127.0.0.1:3001", "untrusted.example", "/api/v1/runs/demo/terminal", 403},
		{"192.0.2.2:3001", "192.0.2.1", "/api/v1/runs/demo", 204},
		{"127.0.0.1:3001", "localhost", "/api/v1/runs/demo/terminal/session", 204},
		{"192.0.2.2:3001", "192.0.2.1", "/api/v1/runs/demo/terminal/session", 403},
		{"192.0.2.2:3001", "localhost", "/api/v1/runs/demo/terminal/stream", 403},
		{"192.0.2.2:3001", "192.0.2.1", "/api/v1/runs/demo/terminal/launch", 403},
		{"127.0.0.1:3001", "untrusted.example", "/api/v1/runs/demo/terminal/stream", 403},
		{"127.0.0.1:3001", "localhost", "/api/v1/agents/demo-1/terminal", 204},
		{"192.0.2.2:3001", "localhost", "/api/v1/agents/demo-1/terminal", 403},
		{"127.0.0.1:3001", "untrusted.example", "/api/v1/agents/demo-1/terminal", 403},
		{"127.0.0.1:3001", "localhost", "/api/v1/agents/demo-1/console", 204},
		{"192.0.2.2:3001", "localhost", "/api/v1/agents/demo-1/console", 403},
		{"192.0.2.2:3001", "192.0.2.1", "/api/v1/agents/demo-1/console/stream", 403},
		{"127.0.0.1:3001", "untrusted.example", "/api/v1/agents/demo-1/console/stream", 403},
		{"192.0.2.2:3001", "192.0.2.1", "/api/v1/agents/demo-1", 204},
	} {
		r := httptest.NewRequest("POST", tc.path, nil)
		r.RemoteAddr = tc.peer
		r.Host = tc.host
		r.Header.Set("X-Forwarded-For", "127.0.0.1")
		r = r.WithContext(auth.WithIdentity(r.Context(), auth.Identity{Kind: "device", Subject: "paired"}))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != tc.want {
			t.Fatalf("%s %s %s: %d, wanted %d", tc.peer, tc.host, tc.path, w.Code, tc.want)
		}
	}
}
