package server

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestPairingExchange(t *testing.T) {
	s, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "cc.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	h := Handler(Options{Network: config.Config{Listen: "192.0.2.4:7788", ListenOverride: true}, Pairings: &auth.Pairings{Devices: s}, Authorizers: []auth.Authorizer{auth.Loopback{}, auth.Device{Store: s}}})
	post := func(path, body string, local bool) *httptest.ResponseRecorder {
		r := httptest.NewRequest("POST", "https://192.0.2.4:7788"+path, strings.NewReader(body))
		if local {
			r.RemoteAddr = "127.0.0.1:10000"
			r.Host = "localhost:7788"
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	if got := post("/api/v1/pairings", "", false); got.Code != 403 {
		t.Fatal("anonymous issuance", got.Code)
	}
	invite := post("/api/v1/pairings", "", true)
	var v apigen.PairingInvitation
	if invite.Code != 201 || json.Unmarshal(invite.Body.Bytes(), &v) != nil || v.Code == "" || !v.ExpiresAt.After(time.Now()) {
		t.Fatal(invite.Code, invite.Body)
	}
	if v.Link != "https://192.0.2.4:7788/pair#"+v.Code || len(v.Modules) < 21 {
		t.Fatal("missing link or QR")
	}
	body := `{"code":"` + v.Code + `","name":"Workshop tablet"}`
	w := post(auth.ExchangePath, body, false)
	cookies := w.Result().Cookies()
	if w.Code != 204 || len(cookies) != 1 {
		t.Fatal(w.Code, w.Body)
	}
	c := cookies[0]
	if !c.HttpOnly || !c.Secure || c.SameSite != http.SameSiteStrictMode || c.Value == "" || c.MaxAge <= 0 {
		t.Fatal("missing cookie attributes")
	}
	if got := post(auth.ExchangePath, body, false); got.Code != 403 {
		t.Fatal("old code accepted", got.Code)
	}
	r := httptest.NewRequest("GET", "https://192.0.2.4:7788/api/v1/network", nil)
	r.AddCookie(c)
	w = httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body)
	}
}

func TestPairingLinkRedemption(t *testing.T) {
	s, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "devices.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	pairings := &auth.Pairings{Devices: s}
	h := Handler(Options{Network: config.Config{Listen: "192.0.2.4:7788", ListenOverride: true}, Pairings: pairings, Authorizers: []auth.Authorizer{auth.Loopback{}, auth.Device{Store: s}}})
	code, _ := pairings.Issue()
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("GET", "http://192.0.2.4:7788/pair", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), "location.hash") {
		t.Fatalf("landing %d", w.Code)
	}
	r := httptest.NewRequest("POST", "http://192.0.2.4:7788/pair", strings.NewReader("code="+code))
	r.Header.Set("Origin", "http://192.0.2.4:7788")
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	w = httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != 303 || w.Header().Get("Location") != "/" || len(w.Result().Cookies()) != 1 {
		t.Fatalf("pairing response %d", w.Code)
	}
}
