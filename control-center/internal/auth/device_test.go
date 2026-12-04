package auth_test

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestPairedDevice(t *testing.T) {
	ctx := context.Background()
	s, err := store.Open(ctx, filepath.Join(t.TempDir(), "devices.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	token := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	hash := sha256.Sum256([]byte(token))
	if _, err := s.DB.ExecContext(ctx, "INSERT INTO devices(id,token_hash,paired_at) VALUES('dev-1',?,CURRENT_TIMESTAMP)", hash[:]); err != nil {
		t.Fatal(err)
	}

	h := auth.Middleware(nil, auth.Loopback{}, auth.Device{Store: s})(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, ok := auth.FromContext(r.Context())
		if !ok || id.Kind != "device" || id.Subject != "dev-1" || id.Principal != auth.AdminPrincipal {
			t.Fatalf("identity %+v", id)
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	check := func(path, origin, bearer, cookie string, expected int) {
		t.Helper()
		req := httptest.NewRequest("GET", "http://192.0.2.1:7788"+path, nil)
		req.RemoteAddr = "192.0.2.2:4500"
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		if cookie != "" {
			req.AddCookie(&http.Cookie{Name: auth.DeviceCookie, Value: cookie})
		}
		if origin != "" {
			req.Header.Set("Origin", origin)
		}
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != expected {
			t.Fatalf("%s: status %d, wanted %d", path, rec.Code, expected)
		}
	}
	for _, path := range []string{"/", "/api/v1/runs", "/api/v1/events", "/mcp"} {
		check(path, "http://192.0.2.1:7788", "", token, http.StatusNoContent)
		check(path, "", token, "", http.StatusNoContent)
		check(path, "", "expired", "", http.StatusForbidden)
		check(path, "", "", "", http.StatusForbidden)
		check(path, "http://other.example", "", token, http.StatusForbidden)
	}
	var seen string
	if err := s.DB.QueryRowContext(ctx, "SELECT last_seen_at FROM devices WHERE id='dev-1'").Scan(&seen); err != nil || seen == "" {
		t.Fatalf("no last use: %v", err)
	}
	if _, err := s.DB.ExecContext(ctx, "UPDATE devices SET revoked_at=CURRENT_TIMESTAMP WHERE id='dev-1'"); err != nil {
		t.Fatal(err)
	}
	check("/api/v1/runs", "", token, "", http.StatusForbidden)
}
