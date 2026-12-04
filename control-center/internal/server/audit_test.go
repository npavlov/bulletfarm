package server

import (
	"bytes"
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/auth"
)

func TestAuditAttributesAuthenticatedMutation(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&buf, nil))
	h := logRequests(logger, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(204) }))
	r := httptest.NewRequest("PUT", "/api/v1/network?private=value", nil)
	r.Header.Set("Authorization", "Bearer test-credential")
	r = r.WithContext(auth.WithIdentity(context.Background(), auth.Identity{Principal: auth.AdminPrincipal, Kind: "device", Subject: "dev-a"}))
	h.ServeHTTP(httptest.NewRecorder(), r)
	var record map[string]any
	if err := json.Unmarshal(buf.Bytes(), &record); err != nil {
		t.Fatal(err)
	}
	if record["principal"] != "admin" || record["auth_kind"] != "device" || record["subject"] != "dev-a" || strings.Contains(buf.String(), "private") || strings.Contains(buf.String(), "test-credential") {
		t.Fatal("invalid audit fields", buf.String())
	}
}
