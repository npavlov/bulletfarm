package server

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"
	"unicode"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type designFixtureRunner struct{ *gcexec.Fake }

// The production runner passes edited Markdown in a private temporary file.
func (r designFixtureRunner) Run(ctx context.Context, args ...string) ([]byte, error) {
	if len(args) > 4 && args[0] == "bulletfarm" && args[1] == "design" && args[3] == "--file" {
		content, err := os.ReadFile(args[4])
		if err != nil || string(content) != "# Revised design\n" {
			return nil, fmt.Errorf("unexpected design file: %v", err)
		}
		args = slices.Clone(args)
		args[4] = "<edit>"
	}
	return r.Fake.Run(ctx, args...)
}

func checkMCPInventory(t *testing.T, tools []*mcp.Tool) {
	t.Helper()
	names := make(map[string]bool, len(tools))
	for _, tool := range tools {
		if strings.Contains(tool.Name, "terminal") {
			t.Fatalf("local-only terminal exposed as %s", tool.Name)
		}
		names[tool.Name] = true
	}
	contract := reflect.TypeFor[apigen.StrictServerInterface]()
	for i := range contract.NumMethod() {
		op := contract.Method(i).Name
		// Pairing exchange establishes the authentication required to enter MCP.
		if op == "ExchangePairing" || op == "OpenRunTerminal" {
			continue
		}
		var name strings.Builder
		for i, r := range op {
			if i != 0 && unicode.IsUpper(r) {
				name.WriteByte('_')
			}
			name.WriteRune(unicode.ToLower(r))
		}
		if !names[name.String()] {
			t.Errorf("operator API %s has no advertised MCP tool %s", op, name.String())
		}
	}
}

func TestMCPOperatorActions(t *testing.T) {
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
	for _, action := range []string{"start", "stop", "status"} {
		f.Set("bulletfarm env "+action+" bf-run-1 --json", `{"runId":"bf-run-1","state":"stopped","log":"","url":"","message":""}`)
	}
	f.Set("bulletfarm retry-gate bf-run-1 gate-1 --operator admin --json", `{"runId":"bf-run-1","gateId":"gate-1","attempt":1,"action":"retry","outcome":"error","operator":"admin"}`)
	f.Set("bulletfarm skip-gate bf-run-1 gate-1 --operator admin --reason Fixture outage --json", `{"runId":"bf-run-1","gateId":"gate-1","attempt":1,"action":"skip","outcome":"skipped","operator":"admin","reason":"Fixture outage"}`)
	f.Set("bulletfarm rework bf-run-1 --note Fix formatting --unit format --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"/tmp/design.md","plan_generation":1}`)
	f.Set("bulletfarm qa bf-run-1 --json", `{"sourceRunId":"bf-run-1","qaRunId":"bf-qa","headSha":"abcd","state":"running"}`)
	f.Set("bulletfarm qa reports bf-run-1 --json", `{"sourceRunId":"bf-run-1","reports":[]}`)
	f.Set("bulletfarm worktree list-stale --json", `{"worktrees":[]}`)
	f.Set("bulletfarm worktree clean-stale", "")
	digest := strings.Repeat("a", 64)
	f.Set("bulletfarm review-fixes bf-run-1 --json", `{"runId":"bf-run-1","changeUrl":"https://example.invalid/pr/1","headSha":"abc","snapshot":"`+digest+`","comments":[{"id":"gitlab-note:23","author":"reviewer","body":"Handle empty results."}]}`)
	f.Set("bulletfarm review-fixes bf-run-1 --snapshot "+digest+" --comment gitlab-note:23 --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"","plan_generation":1}`)
	design := `{"run_id":"bf-run-1","phase":"awaiting_approval","design_path":"/tmp/example/design.md","plan_generation":1,"content":"# Revised design\n","sha256":"` + digest + `"}`
	f.Set("bulletfarm design bf-run-1 --json", design)
	f.Set("bulletfarm design bf-run-1 --file <edit> --if-sha256 "+digest+" --json", design)
	f.Set("bulletfarm review --order review-demo --dry-run --json 7", `{"order":"review-demo","status":"preview","changes":[{"number":7,"title":"Example","url":"https://example.org/change/7","headSha":"abc123"}]}`)
	for _, flags := range []string{"--mode manual --max-hands 4", "--mode automatic --max-hands 2", "--mode manual --max-hands 4 --flow direct --no-tester"} {
		f.Set("bulletfarm dispatch specs/example "+flags+" --json", `{"run_id":"bf-new","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":1,"plan_workflow":"demo-plan"}`)
	}
	f.Set("bulletfarm abort bf-run-1 --json", `{"runId":"bf-run-1","track":"pipeline","stoppedSessions":[],"retainedWorktrees":[]}`)
	f.Set("bulletfarm approve bf-run-1 --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"/tmp/example/design.md","plan_generation":1,"workflow_id":"demo-build","convoy_id":"demo-units"}`)
	f.Set("bulletfarm send-back bf-run-1 --note Add acceptance checks --json", `{"run_id":"bf-run-1","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":2,"plan_workflow":"demo-plan"}`)
	f.Set("bulletfarm order list --json", `{"orders":[]}`)
	h := Handler(Options{
		Source: &livestate.Client{Runner: designFixtureRunner{f}}, Store: s, Devices: s,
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
	checkMCPInventory(t, tools.Tools)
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
	for _, name := range []string{"get_run_environment", "start_run_environment", "stop_run_environment"} {
		call(name, map[string]any{"id": "bf-run-1"})
	}
	call("get_run_design", map[string]any{"id": "bf-run-1"})
	call("edit_run_design", map[string]any{"id": "bf-run-1", "content": "# Revised design\n", "sha256": digest})
	call("set_model_price", map[string]any{"model": "example/model", "input": "1", "output": "2", "cacheRead": "0.1", "cacheWrite": "1.5"})
	call("set_budget", map[string]any{"scope": "run", "run": "bf-run-1", "limit": 500})
	call("get_budgets", map[string]any{"run": "bf-run-1"})
	call("get_usage", map[string]any{"group": "unit", "run": "bf-run-1"})
	call("list_model_prices", map[string]any{})
	call("list_review_feedback", map[string]any{"id": "bf-run-1"})
	call("apply_review_feedback", map[string]any{"id": "bf-run-1", "snapshot": digest, "comments": []string{"gitlab-note:23"}})
	call("rework_run", map[string]any{"id": "bf-run-1", "note": "Fix formatting", "units": []string{"format"}})
	call("start_manual_qa", map[string]any{"id": "bf-run-1"})
	call("list_manual_qa_reports", map[string]any{"id": "bf-run-1"})
	call("dispatch_review", map[string]any{"order": "review-demo", "change": "7", "dryRun": true})
	call("dispatch_run", map[string]any{"spec": "specs/example"})
	call("dispatch_run", map[string]any{"spec": "specs/example", "mode": "automatic", "max_hands": 2})
	call("dispatch_run", map[string]any{"spec": "specs/example", "flow": "direct", "tester": false})
	call("retry_gate", map[string]any{"id": "bf-run-1", "gate": "gate-1"})
	call("skip_gate", map[string]any{"id": "bf-run-1", "gate": "gate-1", "reason": "Fixture outage"})
	call("abort_run", map[string]any{"id": "bf-run-1"})
	call("approve_run_design", map[string]any{"id": "bf-run-1"})
	call("send_back_run_design", map[string]any{"id": "bf-run-1", "note": "Add acceptance checks"})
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
	call("list_stale_worktrees", map[string]any{})
	call("clean_stale_worktrees", map[string]any{})
	backup := call("back_up_database", map[string]any{})
	meta, ok := backup.StructuredContent.(map[string]any)
	name, valid := meta["filename"].(string)
	if !ok || !valid || len(meta) != 1 || !filepath.IsLocal(name) || filepath.Base(name) != name {
		t.Fatalf("backup must return only its host filename: %v", meta)
	}
	dir := filepath.Join(filepath.Dir(s.Path), "backups")
	info, err := os.Stat(filepath.Join(dir, name))
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("backup permissions: %v %v", info, err)
	}
	call("reset_derived_history", map[string]any{})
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
