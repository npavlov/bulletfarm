package server

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestMCPDeviceAndReviewOperations(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	s, err := store.Open(ctx, filepath.Join(t.TempDir(), "cc.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	token := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	hash := sha256.Sum256([]byte(token))
	if err := s.RegisterDevice(ctx, "dev-one", "Tablet", hash[:], time.Now()); err != nil {
		t.Fatal(err)
	}
	f := newFake()
	settings := `{"caps":{},"filters":{},"forge":"github","repository":"example/widgets"}`
	for _, act := range []string{"create", "edit"} {
		f.Set("bulletfarm order "+act+" review-demo --settings "+settings, "")
	}
	for _, act := range []string{"enable", "disable", "remove"} {
		f.Set("bulletfarm order "+act+" review-demo", "")
	}
	f.Set("bulletfarm order list --json", `{"orders":[]}`)
	h := Handler(Options{
		Source: &livestate.Client{Runner: f}, Store: s, Devices: s,
		Network:  config.Config{Listen: "192.0.2.20:7788", CityDir: t.TempDir()},
		Pairings: &auth.Pairings{Devices: s}, Authorizers: []auth.Authorizer{auth.Loopback{}, auth.Device{Store: s}},
	})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { r.RemoteAddr = "192.0.2.30:5010"; h.ServeHTTP(w, r) }))
	defer srv.Close()
	client := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "1"}, nil)
	transport := &mcp.StreamableClientTransport{Endpoint: srv.URL + "/mcp", HTTPClient: srv.Client(), MaxRetries: -1, DisableStandaloneSSE: true}
	if session, err := client.Connect(ctx, transport, nil); err == nil {
		session.Close()
		t.Fatal("unpaired remote connected")
	}
	jar, _ := cookiejar.New(nil)
	u, _ := url.Parse(srv.URL)
	jar.SetCookies(u, []*http.Cookie{{Name: auth.DeviceCookie, Value: token, Path: "/"}})
	srv.Client().Jar = jar
	session, err := client.Connect(ctx, transport, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	tools, err := session.ListTools(ctx, nil)
	if err != nil {
		t.Fatal(err)
	}
	for _, tool := range tools.Tools {
		if tool.Name == "open_terminal" {
			t.Fatal("terminal exposed")
		}
	}
	call := func(name string, args map[string]any) *mcp.CallToolResult {
		t.Helper()
		result, err := session.CallTool(ctx, &mcp.CallToolParams{Name: name, Arguments: args})
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		dbg, _ := json.Marshal(result.Content)
		if result.IsError {
			t.Fatalf("%s: %s", name, dbg)
		}
		return result
	}
	for _, name := range []string{"get_health", "list_runs", "list_orders", "list_review_orders", "get_network", "create_pairing"} {
		call(name, map[string]any{})
	}
	call("get_run", map[string]any{"id": "bf-run-1"})
	call("set_network", map[string]any{"access": "lan"})
	call("list_review_history", map[string]any{"limit": 1, "offset": 0})
	invalid, err := session.CallTool(ctx, &mcp.CallToolParams{Name: "list_review_history", Arguments: map[string]int{"limit": 0}})
	if err != nil || !invalid.IsError {
		t.Fatalf("invalid pagination: %v, %v", invalid, err)
	}
	args := map[string]any{"name": "review-demo", "settings": map[string]any{"forge": "github", "repository": "example/widgets"}}
	call("create_review_order", args)
	call("edit_review_order", args)
	call("set_review_order_enabled", map[string]any{"name": "review-demo", "enabled": true})
	call("set_review_order_enabled", map[string]any{"name": "review-demo", "enabled": false})
	call("remove_review_order", map[string]any{"name": "review-demo"})
	devices := call("list_devices", map[string]any{})
	var list struct {
		Devices []struct {
			ID      string
			Current bool
		}
	}
	raw, _ := json.Marshal(devices.StructuredContent)
	if json.Unmarshal(raw, &list) != nil || len(list.Devices) != 1 || list.Devices[0].ID != "dev-one" || !list.Devices[0].Current {
		t.Fatalf("device identity missing from tool context: %s", raw)
	}
	other := sha256.Sum256([]byte("other device"))
	if err := s.RegisterDevice(ctx, "dev-two", "Laptop", other[:], time.Now()); err != nil {
		t.Fatal(err)
	}
	call("revoke_device", map[string]any{"id": "dev-two"})
}
