package auth

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func serve(t *testing.T, remote, host string, authorizers ...Authorizer) (*httptest.ResponseRecorder, Identity) {
	t.Helper()
	var got Identity
	h := Middleware(nil, authorizers...)(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got, _ = FromContext(r.Context())
		w.WriteHeader(http.StatusNoContent)
	}))
	req := httptest.NewRequest(http.MethodGet, "/api/v1/runs", nil)
	req.RemoteAddr = remote
	req.Host = host
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec, got
}

func TestLoopbackAllowed(t *testing.T) {
	for _, tc := range []struct{ remote, host string }{
		{"127.0.0.1:50000", "127.0.0.1:7788"},
		{"127.0.0.1:50000", "localhost:7788"},
		{"127.10.0.3:50000", "localhost"},
		{"[::1]:50000", "[::1]:7788"},
		{"[::ffff:127.0.0.1]:50000", "app.localhost:5173"},
		{"127.0.0.1:50000", ""},
	} {
		rec, id := serve(t, tc.remote, tc.host, Loopback{})
		if rec.Code != http.StatusNoContent || id.Kind != "local" || id.Principal != AdminPrincipal {
			t.Errorf("%s host %q: code %d identity %+v", tc.remote, tc.host, rec.Code, id)
		}
	}
}

func TestRemoteRefused(t *testing.T) {
	for _, remote := range []string{"192.168.1.20:50000", "10.0.0.5:1", "[fe80::1]:2", "[2001:db8::1]:3", "garbage"} {
		rec, _ := serve(t, remote, "192.168.1.10:7788", Loopback{})
		if rec.Code != http.StatusForbidden {
			t.Fatalf("%s: code %d", remote, rec.Code)
		}
		var body map[string]string
		if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if body["error"] != "device_token_required" || body["message"] == "" {
			t.Fatalf("%s: body %v", remote, body)
		}
	}
}

func TestForwardedHeadersIgnored(t *testing.T) {
	h := Middleware(nil, Loopback{})(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "192.168.1.20:50000"
	req.Header.Set("X-Forwarded-For", "127.0.0.1")
	req.Header.Set("Forwarded", "for=127.0.0.1")
	req.Host = "localhost"
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("spoofed forwarding header admitted: %d", rec.Code)
	}
}

func TestRebindingHostRefused(t *testing.T) {
	rec, _ := serve(t, "127.0.0.1:50000", "attacker.example:7788", Loopback{})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("code %d", rec.Code)
	}
	var body map[string]string
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if body["error"] != "host_not_allowed" {
		t.Fatalf("body %v", body)
	}
}

type tokenAuthorizer struct{}

func (tokenAuthorizer) Authorize(r *http.Request) (Identity, error) {
	if r.Header.Get("Authorization") == "Bearer good" {
		return Identity{Kind: "device", Subject: "dev-1"}, nil
	}
	return Identity{}, ErrNotAuthorized
}

func TestChainSeam(t *testing.T) {
	h := Middleware(nil, Loopback{}, tokenAuthorizer{})(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, _ := FromContext(r.Context())
		_, _ = w.Write([]byte(id.Kind + ":" + id.Subject))
	}))
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "192.168.1.20:50000"
	req.Header.Set("Authorization", "Bearer good")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || rec.Body.String() != "device:dev-1" {
		t.Fatalf("code %d body %q", rec.Code, rec.Body.String())
	}
}
