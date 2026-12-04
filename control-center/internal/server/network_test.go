package server

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
)

func TestNetworkSetting(t *testing.T) {
	city := t.TempDir()
	cfg, err := config.Parse([]string{"-city", city}, func(string) string { return "" }, city, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	api := Handler(Options{Network: cfg})
	request := func(method, body, origin string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, "http://localhost/api/v1/network", strings.NewReader(body))
		r.RemoteAddr = "127.0.0.1:1234"
		r.Header.Set("Content-Type", "application/json")
		if origin != "" {
			r.Header.Set("Origin", origin)
		}
		w := httptest.NewRecorder()
		api.ServeHTTP(w, r)
		return w
	}
	check := func(method, body, current, next string) {
		t.Helper()
		w := request(method, body, "")
		var got apigen.NetworkSettings
		if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.CurrentListen != current || got.NextListen != next {
			t.Fatalf("%s %s: %d %s", method, body, w.Code, w.Body)
		}
	}
	check("GET", "", config.DefaultListen, config.DefaultListen)
	if w := request("PUT", "{}", ""); w.Code != http.StatusBadRequest {
		t.Fatalf("missing access: %d", w.Code)
	}
	if w := request("PUT", `{"access":"lan"}`, "https://example.org"); w.Code != http.StatusForbidden {
		t.Fatalf("foreign origin: %d", w.Code)
	}
	check("PUT", `{"access":"lan"}`, config.DefaultListen, config.LANListen)
	cfg, err = config.Parse(cfg.ServeArgs(), func(string) string { return "" }, city, io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	api = Handler(Options{Network: cfg})
	check("GET", "", config.LANListen, config.LANListen)
	check("PUT", `{"access":"local"}`, config.LANListen, config.DefaultListen)
	cfg.ListenOverride = true
	api = Handler(Options{Network: cfg})
	if w := request("PUT", `{"access":"lan"}`, ""); w.Code != http.StatusConflict {
		t.Fatalf("startup override: %d", w.Code)
	}
}
