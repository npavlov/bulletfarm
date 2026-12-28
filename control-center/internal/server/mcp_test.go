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
	// So does every changed spec file.
	args = slices.Clone(args)
	for i, arg := range args {
		if i == 0 || args[i-1] != "--spec" {
			continue
		}
		path, file, _ := strings.Cut(arg, "=")
		content, err := os.ReadFile(file)
		if err != nil || string(content) != "New text\n" {
			return nil, fmt.Errorf("unexpected spec file: %v", err)
		}
		args[i] = path + "=<edit>"
	}
	return profileFixtureRunner(r).Run(ctx, args...)
}

func checkMCPInventory(t *testing.T, tools []*mcp.Tool) {
	t.Helper()
	names := make(map[string]bool, len(tools))
	for _, tool := range tools {
		if strings.Contains(tool.Name, "terminal") || strings.Contains(tool.Name, "console") {
			t.Fatalf("local-only terminal exposed as %s", tool.Name)
		}
		if strings.Contains(tool.Description, "Witness") {
			t.Fatalf("former product name in MCP description for %s: %s", tool.Name, tool.Description)
		}
		names[tool.Name] = true
	}
	contract := reflect.TypeFor[apigen.StrictServerInterface]()
	for i := range contract.NumMethod() {
		op := contract.Method(i).Name
		// Pairing exchange establishes the authentication required to enter MCP.
		if op == "ExchangePairing" || op == "OpenRunTerminal" || op == "OpenAgentTerminal" ||
			op == "CreateRunTerminalSession" || op == "LaunchRunTerminal" || op == "CreateAgentConsole" {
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
	addProfileResponses(f)
	settings := `{"caps":{},"filters":{},"forge":"github","repository":"example/widgets"}`
	for _, act := range []string{"create", "edit"} {
		f.Set("bulletfarm order "+act+" review-demo --settings "+settings, "")
	}
	for _, act := range []string{"enable", "disable", "remove"} {
		f.Set("bulletfarm order "+act+" review-demo", "")
		f.Set("bulletfarm qa-order "+act+" qa-demo", "")
	}
	qaSettings := `{"forge":"github","repository":"example/widgets"}`
	for _, act := range []string{"create", "edit"} {
		f.Set("bulletfarm qa-order "+act+" qa-demo --settings "+qaSettings, "")
	}
	f.Set("bulletfarm qa-order list --json", `{"orders":[]}`)
	for _, action := range []string{"start", "stop", "status"} {
		f.Set("bulletfarm env --host-runtime "+action+" bf-run-1 --json", `{"runId":"bf-run-1","state":"stopped","log":"","url":"","message":""}`)
	}
	f.Set("bulletfarm retry-gate bf-run-1 gate-1 --operator admin --json", `{"runId":"bf-run-1","gateId":"gate-1","attempt":1,"action":"retry","outcome":"error","operator":"admin"}`)
	f.Set("bulletfarm skip-gate bf-run-1 gate-1 --operator admin --reason Fixture outage --json", `{"runId":"bf-run-1","gateId":"gate-1","attempt":1,"action":"skip","outcome":"skipped","operator":"admin","reason":"Fixture outage"}`)
	f.Set("bulletfarm update bf-run-1 --check --json", `{"runId":"bf-run-1","target":"main","targetCommit":"abc","behind":3,"verifiedBase":"def","sameFileCount":1,"sameFiles":["src/export.go"],"worktree":true,"changeState":"open","profileChange":"incoming","update":{"available":true},"localBuild":{"available":true}}`)
	f.Set("bulletfarm update bf-run-1 --json", `{"runId":"bf-run-1","phase":"updating","target":"main","targetCommit":"abc","behind":3,"merge":"clean","spendsTokens":false,"summary":"main merged cleanly"}`)
	f.Set("bulletfarm rework bf-run-1 --note Fix formatting --unit format --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"/tmp/design.md","plan_generation":1}`)
	f.Set("bulletfarm rework bf-run-1 --note Fix rows --light --criterion=Every row --becomes=The first 500 rows --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"/tmp/design.md","plan_generation":1}`)
	f.Set("bulletfarm rework bf-run-1 --note Fix CI --failing-checks --json", `{"run_id":"bf-run-1","phase":"planning","design_path":"/tmp/design.md","plan_generation":2}`)
	f.Set("bulletfarm checks bf-run-1 --json", failingChecks)
	f.Set("bulletfarm checks --json", `{"readAt":"2026-12-16T10:00:00Z","omitted":0,"runs":[{"runId":"bf-run-1","headSha":"abc","checksState":"failed"}]}`)
	f.Set("bulletfarm qa bf-run-1 --json", `{"sourceRunId":"bf-run-1","qaRunId":"bf-qa","headSha":"abcd","state":"running"}`)
	f.Set("bulletfarm qa reports bf-run-1 --json", `{"sourceRunId":"bf-run-1","reports":[]}`)
	f.Set("bulletfarm changes bf-run-1 --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[{"path":"main.go","oldPath":"","status":"modified","binary":false}]}`)
	f.Set("bulletfarm changes bf-run-1 --path main.go --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","files":[{"path":"main.go","oldPath":"","status":"modified","binary":false}],"selected":{"path":"main.go","oldPath":"","status":"modified","binary":false,"patch":"@@ -1 +1 @@\n-old\n+new\n"}}`)
	f.Set("bulletfarm changes bf-run-1 --path main.go --context 20 --json", `{"runId":"bf-run-1","state":"ready","baseCommit":"abc","worktree":"/tmp/run","headCommit":"def","branch":"bulletfarm/run-bf-run-1","totals":{"files":1,"added":1,"removed":1},"files":[{"path":"main.go","oldPath":"","status":"modified","binary":false,"added":1,"removed":1,"scope":"uncommitted"}],"selected":{"path":"main.go","oldPath":"","status":"modified","binary":false,"added":1,"removed":1,"scope":"uncommitted","patch":"@@ -1,20 +1,20 @@\n-old\n+new\n"}}`)
	f.Set("bulletfarm worktree list-stale --json", `{"worktrees":[]}`)
	f.Set("bulletfarm worktree clean-stale", "")
	f.Set("bulletfarm doctor --json", `{"ready":true,"checks":[{"name":"gc","ok":true,"detail":"1.5.1","fix":""}]}`)
	f.SetResponse("bulletfarm preflight --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stdout: []byte(`{"city":"/tmp/city","ready":false,"checks":[{"name":"forge-push","ok":false,"detail":"origin refused to authenticate a push"}]}`)}})
	digest := strings.Repeat("a", 64)
	f.Set("bulletfarm review-fixes bf-run-1 --json", `{"runId":"bf-run-1","changeUrl":"https://example.invalid/pr/1","headSha":"abc","snapshot":"`+digest+`","comments":[{"id":"gitlab-note:23","author":"reviewer","body":"Handle empty results."}]}`)
	f.Set("bulletfarm review-fixes bf-run-1 --snapshot "+digest+" --comment gitlab-note:23 --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"","plan_generation":1}`)
	f.Set("bulletfarm review-fixes bf-run-1 --snapshot "+digest+" --finding rv-1:2 --note=Keep the limit --light --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"","plan_generation":1}`)
	design := `{"run_id":"bf-run-1","phase":"awaiting_approval","design_path":"/tmp/example/design.md","plan_generation":1,"content":"# Revised design\n","sha256":"` + digest + `"}`
	f.Set("bulletfarm design bf-run-1 --json", design)
	f.Set("bulletfarm design bf-run-1 --file <edit> --if-sha256 "+digest+" --json", design)
	f.Set("bulletfarm review --order review-demo --dry-run --json 7", `{"order":"review-demo","status":"preview","changes":[{"number":7,"title":"Example","url":"https://example.org/change/7","headSha":"abc123"}]}`)
	for _, flags := range []string{"--mode manual", "--mode automatic", "--mode manual --flow direct --no-tester"} {
		f.Set("bulletfarm dispatch specs/example "+flags+" --json", `{"run_id":"bf-new","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":1,"plan_workflow":"demo-plan"}`)
	}
	f.Set("bulletfarm abort bf-run-1 --json", `{"runId":"bf-run-1","track":"pipeline","stoppedSessions":[],"retainedWorktrees":[]}`)
	f.Set("bulletfarm approve bf-run-1 --json", `{"run_id":"bf-run-1","phase":"implementing","design_path":"/tmp/example/design.md","plan_generation":1,"workflow_id":"demo-build","convoy_id":"demo-units"}`)
	f.Set("bulletfarm send-back bf-run-1 --note Add acceptance checks --json", `{"run_id":"bf-run-1","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":2,"plan_workflow":"demo-plan"}`)
	questions := `{"run_id":"bf-run-1","phase":"awaiting_answers","flow":"full","mode":"ask","state":"waiting","role":"architect","questions":[{"id":"q1","question":"Keep the old format?","why":"It changes the reader.","default":"Keep it."}],"path":"specs/example/questions.md"}`
	f.Set("bulletfarm questions bf-run-1 --json", questions)
	f.Set("bulletfarm answer bf-run-1 --answer q1=Drop it --by the operator (panel or MCP) --json", strings.Replace(questions, `"state":"waiting"`, `"state":"answered"`, 1))
	f.Set("bulletfarm answer bf-run-1 --defaults --by the operator (panel or MCP) --json", strings.Replace(questions, `"state":"waiting"`, `"state":"answered"`, 1))
	f.Set("bulletfarm answer bf-run-1 --defaults --spec notes/spec.md=<edit> --by the operator (panel or MCP) --json", strings.Replace(questions, `"state":"waiting"`, `"state":"answered"`, 1))
	corrected := strings.Replace(questions, `"path":"specs/example/questions.md"`, `"path":"specs/example/questions.md","answers_revision":1,"can_correct":true,"corrections":[{"revision":1,"at":"2026-12-08T10:00:00Z","by":"operator","text":"Rows are capped."}]`, 1)
	f.Set("bulletfarm correct bf-run-1 --answer q1=Keep it --note Rows are capped. --spec spec.md=<edit> --by the operator (panel or MCP) --json", corrected)
	f.Set("bulletfarm dispatch specs/example --mode manual --questions assume --json", `{"run_id":"bf-new","phase":"planning","design_path":"/tmp/example/design.md","plan_generation":1,"plan_workflow":"demo-plan"}`)
	f.Set("bulletfarm order list --json", `{"orders":[]}`)
	f.Set("bulletfarm rig list --json", rigListing)
	f.Set("bulletfarm rig add --rig-path=/tmp/widgets --name=widgets --repo=example/widgets --yes", "Rig:            widgets (/tmp/widgets)\n")
	f.Set("bulletfarm rig remove app", "")
	f.Set("rig list --json", `{"ok":true,"rigs":[{"name":"app"}]}`)
	f.Set("--rig app bd list --all --type convoy --metadata-field bf.rig=app --has-metadata-key bf.flow --brief --limit 0 --json", `[{"id":"feature-finished","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full"}}]`)
	f.Set("--rig app bd show --include-dependents --json --id=feature-finished", `[{"id":"feature-finished","title":"Finished feature","status":"closed","metadata":{"bf.rig":"app","bf.flow":"full","bf.published_head":"0123456789abcdef0123456789abcdef01234567"}}]`)
	f.Set("--rig app bd list --all --status closed --type convoy --metadata-field bf.rig=app --brief --limit 0 --json", `[
		{"id":"feature-aborted","title":"Aborted feature","status":"closed","closed_at":"2026-01-02T03:04:05Z","metadata":{"bf.rig":"app","bf.flow":"direct","bf.phase":"aborted","bf.spec_dir":"specs/aborted"}},
		{"id":"units-convoy","title":"Units for feature-aborted","status":"closed","metadata":{}}]`)
	f.Set("--rig app bd list --all --status closed --has-metadata-key bf.review_watch --brief --limit 0 --json", `[
		{"id":"review-done","title":"Review example/widgets #7","status":"closed","closed_at":"2026-01-03T03:04:05Z","metadata":{"bf.review_watch":"github/github.com/example/widgets","bf.review_outcome":"pass","bf.forge":"github","bf.repository":"example/widgets","bf.change_number":7}}]`)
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
	for _, tool := range tools.Tools {
		if (tool.Name == "rework_run" || tool.Name == "apply_review_feedback") && !strings.Contains(tool.Description, "full round") {
			t.Fatalf("%s does not say when a full round is needed: %s", tool.Name, tool.Description)
		}
		if tool.Name == "dispatch_review" && !strings.Contains(tool.Description, "Code Review") {
			t.Fatalf("manual review tool does not use the product name: %s", tool.Description)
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
		// The MCP specification types structured content as an object; clients
		// that check it refuse the whole result when it is an array.
		if _, ok := result.StructuredContent.(map[string]any); !ok {
			t.Errorf("%s: structured content is %T, not an object", name, result.StructuredContent)
		}
		return result
	}
	for _, name := range []string{"get_health", "list_runs", "list_orders", "list_review_orders", "list_qa_orders", "get_network", "create_pairing", "get_service_context", "list_rigs"} {
		call(name, map[string]any{})
	}
	added := call("add_rig", map[string]any{"path": "/tmp/widgets", "name": "widgets", "repository": "example/widgets"})
	if out, _ := json.Marshal(added.StructuredContent); !strings.Contains(string(out), "widgets (/tmp/widgets)") {
		t.Fatalf("add_rig output: %s", out)
	}
	call("remove_rig", map[string]any{"name": "app"})
	if result, err := session.CallTool(ctx, &mcp.CallToolParams{Name: "remove_rig", Arguments: map[string]any{"name": "demo-city"}}); err != nil || !result.IsError {
		t.Fatalf("remove_rig of the HQ store: %v %+v", err, result)
	}
	completedResult := call("list_runs", map[string]any{"featuresOnly": true, "includeCompleted": true})
	completedJSON, _ := json.Marshal(completedResult.StructuredContent)
	var completedRuns apigen.RunList
	if err := json.Unmarshal(completedJSON, &completedRuns); err != nil || len(completedRuns.Runs) != 1 || completedRuns.Runs[0].PublishedHead != "0123456789abcdef0123456789abcdef01234567" {
		t.Fatalf("list_runs omitted the completed published revision: %s, %v", completedJSON, err)
	}
	finishedResult := call("list_runs", map[string]any{"scope": "finished"})
	finishedJSON, _ := json.Marshal(finishedResult.StructuredContent)
	var finishedRuns apigen.RunList
	if err := json.Unmarshal(finishedJSON, &finishedRuns); err != nil || len(finishedRuns.Runs) != 2 ||
		finishedRuns.Runs[0].Id != "review-done" || finishedRuns.Runs[1].Kind != "feature" || finishedRuns.Runs[1].Source != "specs/aborted" ||
		finishedRuns.Runs[1].NextAction.CurrentStep != "Run aborted" {
		t.Fatalf("list_runs scope=finished is not the Harvest: %s, %v", finishedJSON, err)
	}
	health := call("get_health", map[string]any{})
	healthJSON, _ := json.Marshal(health.StructuredContent)
	var healthRead apigen.Health
	if err := json.Unmarshal(healthJSON, &healthRead); err != nil || healthRead.Storage.Database.SizeBytes == 0 || len(healthRead.Storage.Artifacts.Groups) != 4 {
		t.Fatalf("Health storage read model missing from MCP: %s, %v", healthJSON, err)
	}
	started := call("run_readiness_checks", map[string]any{})
	startedJSON, _ := json.Marshal(started.StructuredContent)
	var startedRead apigen.Readiness
	if err := json.Unmarshal(startedJSON, &startedRead); err != nil || len(startedRead.Sources) != 2 || startedRead.StartedAt == nil {
		t.Fatalf("run_readiness_checks did not report the run: %s, %v", startedJSON, err)
	}
	var readiness apigen.Readiness
	for deadline := time.Now().Add(5 * time.Second); ; {
		readJSON, _ := json.Marshal(call("get_readiness", map[string]any{}).StructuredContent)
		if err := json.Unmarshal(readJSON, &readiness); err != nil {
			t.Fatal(err)
		}
		if !readiness.Running || time.Now().After(deadline) {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if readiness.Running || readiness.Ready == nil || *readiness.Ready || readiness.Sources[1].State != apigen.ReadinessNotReady ||
		readiness.Sources[1].Checks[0].Name != "forge-push" {
		t.Fatalf("get_readiness after the run: %+v", readiness)
	}
	for _, name := range []string{"get_run_environment", "start_run_environment", "stop_run_environment"} {
		call(name, map[string]any{"id": "bf-run-1"})
	}
	call("get_run_design", map[string]any{"id": "bf-run-1"})
	profile := call("get_project_profile", map[string]any{})
	profileJSON, _ := json.Marshal(profile.StructuredContent)
	var profileRead apigen.ProjectProfile
	if err := json.Unmarshal(profileJSON, &profileRead); err != nil || profileRead.Verification == nil ||
		profileRead.Verification.Commands[0].Dirty[0] != "out/tool" || profileRead.Confirmed == nil || len(profileRead.LocalPaths) != 1 {
		t.Fatalf("get_project_profile omitted the report, the confirmed profile or the path of this machine: %s, %v", profileJSON, err)
	}
	call("edit_project_profile", map[string]any{"content": profileDraft, "sha256": profileDigest})
	call("verify_project_profile", map[string]any{})
	call("approve_project_profile", map[string]any{"sha256": profileDigest})
	call("discover_project_profile", map[string]any{})
	call("edit_run_design", map[string]any{"id": "bf-run-1", "content": "# Revised design\n", "sha256": digest})
	call("set_model_price", map[string]any{"model": "example/model", "input": "1", "output": "2", "cacheRead": "0.1", "cacheWrite": "1.5"})
	call("set_budget", map[string]any{"scope": "run", "run": "bf-run-1", "limit": 500})
	call("get_budgets", map[string]any{"run": "bf-run-1"})
	call("get_usage", map[string]any{"group": "unit", "run": "bf-run-1"})
	call("get_usage_report", map[string]any{})
	call("list_model_prices", map[string]any{})
	call("list_published_prices", map[string]any{})
	confirmedJSON, _ := json.Marshal(call("confirm_published_prices", map[string]any{"models": []string{"claude-opus-5-6"}}).StructuredContent)
	if !strings.Contains(string(confirmedJSON), "platform.claude.com") {
		t.Fatalf("confirm_published_prices omitted the source: %s", confirmedJSON)
	}
	call("list_review_feedback", map[string]any{"id": "bf-run-1"})
	call("apply_review_feedback", map[string]any{"id": "bf-run-1", "snapshot": digest, "comments": []string{"gitlab-note:23"}})
	call("apply_review_feedback", map[string]any{"id": "bf-run-1", "snapshot": digest, "findings": []string{"rv-1:2"}, "note": "Keep the limit", "light": true})
	call("rework_run", map[string]any{"id": "bf-run-1", "note": "Fix formatting", "units": []string{"format"}})
	call("rework_run", map[string]any{"id": "bf-run-1", "note": "Fix rows", "light": true, "criteria": []map[string]string{{"original": "Every row", "changed": "The first 500 rows"}}})
	checksJSON, _ := json.Marshal(call("get_run_checks", map[string]any{"id": "bf-run-1", "refresh": true}).StructuredContent)
	var checksRead apigen.RunChecks
	if err := json.Unmarshal(checksJSON, &checksRead); err != nil || checksRead.ChecksState != apigen.ChecksFailed || len(checksRead.Checks) != 2 || checksRead.Checks[0].Url == "" {
		t.Fatalf("get_run_checks omitted the failing check: %s, %v", checksJSON, err)
	}
	call("list_run_checks", map[string]any{})
	call("rework_run", map[string]any{"id": "bf-run-1", "note": "Fix CI", "failingChecks": true})
	statusJSON, _ := json.Marshal(call("get_run_update", map[string]any{"id": "bf-run-1"}).StructuredContent)
	var updateRead apigen.RunUpdateStatus
	if err := json.Unmarshal(statusJSON, &updateRead); err != nil || updateRead.Behind == nil || *updateRead.Behind != 3 ||
		updateRead.VerifiedBase != "def" || updateRead.SameFileCount == nil || *updateRead.SameFileCount != 1 || updateRead.SameFiles[0] != "src/export.go" ||
		updateRead.ProfileChange != apigen.Incoming || !updateRead.Update.Available || !updateRead.LocalBuild.Available {
		t.Fatalf("get_run_update: %s, %v", statusJSON, err)
	}
	updatedJSON, _ := json.Marshal(call("update_run", map[string]any{"id": "bf-run-1"}).StructuredContent)
	var updatedRead apigen.RunUpdateResult
	if err := json.Unmarshal(updatedJSON, &updatedRead); err != nil || updatedRead.Merge != apigen.Clean || updatedRead.SpendsTokens {
		t.Fatalf("update_run: %s, %v", updatedJSON, err)
	}
	call("start_manual_qa", map[string]any{"id": "bf-run-1"})
	call("list_manual_qa_reports", map[string]any{"id": "bf-run-1"})
	changesResult := call("get_run_changes", map[string]any{"id": "bf-run-1", "path": "main.go"})
	changesJSON, _ := json.Marshal(changesResult.StructuredContent)
	var changesRead apigen.RunChanges
	if err := json.Unmarshal(changesJSON, &changesRead); err != nil || changesRead.Selected == nil || changesRead.Selected.Patch == "" || len(changesRead.Files) != 1 {
		t.Fatalf("get_run_changes omitted the selected patch: %s, %v", changesJSON, err)
	}
	changesResult = call("get_run_changes", map[string]any{"id": "bf-run-1", "path": "main.go", "context": "20"})
	changesJSON, _ = json.Marshal(changesResult.StructuredContent)
	changesRead = apigen.RunChanges{}
	if err := json.Unmarshal(changesJSON, &changesRead); err != nil || changesRead.Selected == nil || changesRead.Selected.Scope != "uncommitted" ||
		changesRead.Selected.Added == nil || *changesRead.Selected.Added != 1 || changesRead.HeadCommit != "def" || changesRead.Totals == nil || changesRead.Totals.Files != 1 {
		t.Fatalf("get_run_changes omitted context, counts, scope, head or totals: %s, %v", changesJSON, err)
	}
	call("dispatch_review", map[string]any{"order": "review-demo", "change": "7", "dryRun": true})
	call("dispatch_run", map[string]any{"spec": "specs/example"})
	call("dispatch_run", map[string]any{"spec": "specs/example", "mode": "automatic"})
	call("dispatch_run", map[string]any{"spec": "specs/example", "flow": "direct", "tester": false})
	call("retry_gate", map[string]any{"id": "bf-run-1", "gate": "gate-1"})
	call("skip_gate", map[string]any{"id": "bf-run-1", "gate": "gate-1", "reason": "Fixture outage"})
	call("abort_run", map[string]any{"id": "bf-run-1"})
	call("approve_run_design", map[string]any{"id": "bf-run-1"})
	call("send_back_run_design", map[string]any{"id": "bf-run-1", "note": "Add acceptance checks"})
	asked := call("get_run_questions", map[string]any{"id": "bf-run-1"})
	askedJSON, _ := json.Marshal(asked.StructuredContent)
	var askedRead apigen.RunQuestions
	if err := json.Unmarshal(askedJSON, &askedRead); err != nil || askedRead.State != "waiting" || len(askedRead.Questions) != 1 {
		t.Fatalf("get_run_questions: %s, %v", askedJSON, err)
	}
	call("answer_run_questions", map[string]any{"id": "bf-run-1", "answers": map[string]string{"q1": "Drop it"}})
	call("answer_run_questions", map[string]any{"id": "bf-run-1", "defaults": true})
	call("answer_run_questions", map[string]any{"id": "bf-run-1", "defaults": true, "spec_files": []map[string]string{{"path": "notes/spec.md", "content": "New text\n"}}})
	correctedJSON, _ := json.Marshal(call("correct_run", map[string]any{"id": "bf-run-1", "answers": map[string]string{"q1": "Keep it"}, "note": "Rows are capped.",
		"spec_files": []map[string]string{{"path": "spec.md", "content": "New text\n"}}}).StructuredContent)
	var correctedRead apigen.RunQuestions
	if err := json.Unmarshal(correctedJSON, &correctedRead); err != nil || len(correctedRead.Corrections) != 1 || correctedRead.CanCorrect == nil || !*correctedRead.CanCorrect {
		t.Fatalf("correct_run: %s, %v", correctedJSON, err)
	}
	call("dispatch_run", map[string]any{"spec": "specs/example", "questions": "assume"})
	if bad, err := session.CallTool(ctx, &mcp.CallToolParams{Name: "answer_run_questions", Arguments: map[string]any{"id": "bf-run-1"}}); err != nil || !bad.IsError {
		t.Fatalf("an empty answer must be refused: %v, %v", bad, err)
	}
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --id bf-run-1",
		`[{"id":"bf-run-1","status":"open","metadata":{"bf.flow":"full","bf.mode":"manual","bf.questions":"assume","bf.phase":"awaiting_approval","bf.plan_generation":"2"}}]`)
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --metadata-field bf.run_id=bf-run-1", "[]")
	// A gc failure reaches an agent as the short message followed by gc's detail.
	failed, err := session.CallTool(ctx, &mcp.CallToolParams{Name: "abort_run", Arguments: map[string]any{"id": "bf-missing"}})
	if err != nil || !failed.IsError {
		t.Fatalf("a failed gc call must be an error: %v, %v", failed, err)
	}
	failedText, _ := json.Marshal(failed.Content)
	if !strings.Contains(string(failedText), "Gas City did not complete the request.") || !strings.Contains(string(failedText), "gc bulletfarm abort") {
		t.Fatalf("MCP error lacks the message or gc detail: %s", failedText)
	}
	runResult := call("get_run", map[string]any{"id": "bf-run-1"})
	runJSON, _ := json.Marshal(runResult.StructuredContent)
	var runRead apigen.RunDetail
	if err := json.Unmarshal(runJSON, &runRead); err != nil || runRead.NextAction.CurrentStep == "" || runRead.NextAction.AdvanceBy == "" {
		t.Fatalf("get_run omitted confirmed next-action fields: %s, %v", runJSON, err)
	}
	// MCP returns the same lifecycle stages as the panel and the CLI.
	if len(runRead.Stages) != 8 || runRead.Stages[1].Detail != "revision 2" || runRead.Stages[3].Id != "approval" || runRead.Stages[3].State != apigen.RunStageStateWaiting {
		t.Fatalf("get_run omitted lifecycle stages: %s", runJSON)
	}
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
	qaArgs := map[string]any{"name": "qa-demo", "settings": map[string]any{"forge": "github", "repository": "example/widgets"}}
	call("create_qa_order", qaArgs)
	call("edit_qa_order", qaArgs)
	call("set_qa_order_enabled", map[string]any{"name": "qa-demo", "enabled": true})
	call("set_qa_order_enabled", map[string]any{"name": "qa-demo", "enabled": false})
	call("remove_qa_order", map[string]any{"name": "qa-demo"})
	f.Set("bulletfarm review-sweep review-demo --json", `{"order":"review-demo","status":"started","message":"Started 1 review.","runs":[{"number":7,"runId":"rv-1"}]}`)
	f.Set("bulletfarm qa-sweep qa-demo --json", `{"order":"qa-demo","status":"disabled","message":"The automation is disabled.","runs":[]}`)
	f.Set("bd list --all --include-ephemeral --include-gates --limit 0 --json --type convoy --has-metadata-key bf.qa_order",
		`[{"id":"qa-run","status":"open","created_at":"2026-12-02T10:00:00Z","metadata":{"bf.qa_order":"qa-demo","bf.qa_state":"running"}}]`)
	swept := call("sweep_review_order", map[string]any{"name": "review-demo"})
	if raw, _ := json.Marshal(swept.StructuredContent); !strings.Contains(string(raw), `"runId":"rv-1"`) {
		t.Fatalf("sweep_review_order: %s", raw)
	}
	call("sweep_qa_order", map[string]any{"name": "qa-demo"})
	// The last check reaches MCP, so an agent can tell a rule that found
	// nothing from one that never looked.
	for kind, tool := range map[string]string{"order": "list_review_orders", "qa-order": "list_qa_orders"} {
		f.Set("bulletfarm "+kind+" list --json", `{"orders":[{"name":"demo","enabled":true,"forge":"github","repository":"example/widgets",
			"lastCheck":{"startedAt":"2026-12-02T10:00:00.000Z","finishedAt":"2026-12-02T10:00:01.000Z","trigger":"interval","result":"nothing","message":"Nothing to start.","startedRuns":0}}]}`)
		if raw, _ := json.Marshal(call(tool, map[string]any{}).StructuredContent); !strings.Contains(string(raw), `"result":"nothing"`) {
			t.Fatalf("%s: %s", tool, raw)
		}
	}
	qaRuns := call("list_qa_order_runs", map[string]any{"name": "qa-demo", "limit": 5})
	if raw, _ := json.Marshal(qaRuns.StructuredContent); !strings.Contains(string(raw), `"id":"qa-run"`) {
		t.Fatalf("list_qa_order_runs: %s", raw)
	}
	qaPreview := `{"order":"qa-demo","enabled":false,"forge":"github","host":"github.com","repository":"example/widgets","rig":"demo","firstCheck":false,"message":"Would start AI Manual QA for 1 of the 1 open pull request.","changes":[{"number":7,"title":"Add export","url":"https://example.org/7","headSha":"abc","draft":false,"decision":"start","cause":"ready_after_draft","detail":"Became ready.","sourceRunId":"demo-1"}]}`
	f.Set("bulletfarm qa-order verify qa-demo --json", qaPreview)
	f.Set(`bulletfarm qa-order verify qa-demo --settings {"forge":"github","repository":"example/widgets"} --json`, qaPreview)
	for _, args := range []map[string]any{{"name": "qa-demo"}, qaArgs} {
		verified := call("verify_qa_order", args)
		if raw, _ := json.Marshal(verified.StructuredContent); !strings.Contains(string(raw), `"sourceRunId":"demo-1"`) {
			t.Fatalf("verify_qa_order %v: %s", args, raw)
		}
	}
	f.Set(`bulletfarm review --order review-draft --dry-run --settings {"caps":{},"filters":{},"forge":"github","repository":"example/widgets"} --json`,
		`{"order":"review-draft","status":"preview","changes":[]}`)
	call("dispatch_review", map[string]any{"order": "review-draft", "dryRun": true, "settings": map[string]any{"forge": "github", "repository": "example/widgets"}})
	call("list_review_history", map[string]any{"order": "review-demo"})
	call("get_usage", map[string]any{"group": "day", "from": "2026-12-01", "to": "2026-12-07"})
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
