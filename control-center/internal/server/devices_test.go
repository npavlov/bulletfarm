package server

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestRevokeDisconnectsDevice(t *testing.T) {
	s, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "cc.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	token := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	hash := sha256.Sum256([]byte(token))
	if err := s.RegisterDevice(context.Background(), "dev-a", "Tablet", hash[:], time.Now()); err != nil {
		t.Fatal(err)
	}
	b := events.NewBroker(0)
	defer b.Close()
	h := Handler(Options{Devices: s, Broker: b, Authorizers: []auth.Authorizer{auth.Loopback{}, auth.Device{Store: s}}})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { r.RemoteAddr = "192.0.2.4:1000"; h.ServeHTTP(w, r) }))
	defer srv.Close()
	call := func(method, path string) *http.Response {
		t.Helper()
		r, err := http.NewRequest(method, srv.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		r.AddCookie(&http.Cookie{Name: auth.DeviceCookie, Value: token})
		resp, err := srv.Client().Do(r)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	list := call("GET", "/api/v1/devices")
	var result struct{ Devices []apigen.PairedDevice }
	err = json.NewDecoder(list.Body).Decode(&result)
	list.Body.Close()
	if err != nil || len(result.Devices) != 1 || !result.Devices[0].Current || result.Devices[0].LastSeen == "" {
		t.Fatalf("list %+v, err %v", result, err)
	}
	stream := call("GET", "/api/v1/events")
	defer stream.Body.Close()
	if stream.StatusCode != 200 {
		t.Fatal(stream.StatusCode)
	}
	done := make(chan struct{})
	go func() { io.Copy(io.Discard, stream.Body); close(done) }()
	revoke := call("DELETE", "/api/v1/devices/dev-a")
	revoke.Body.Close()
	if revoke.StatusCode != 200 {
		t.Fatal(revoke.StatusCode)
	}
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("revoked stream remained active")
	}
	after := call("GET", "/api/v1/devices")
	after.Body.Close()
	if after.StatusCode != 403 {
		t.Fatal("revoked cookie admitted", after.StatusCode)
	}
}
