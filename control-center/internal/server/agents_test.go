package server

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func TestAgentDirectoryHTTPAndMCP(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig demo session list --state all --json", `{"sessions":[{"id":"gc-one","rig":"demo","template":"bulletfarm.backend","state":"active"},{"id":"gc-old","rig":"demo","template":"bulletfarm.tester","state":"closed"}]}`)
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --status in_progress --has-metadata-key gc.session_id --json", "[]")
	f.Set("bd show missing --json", "[]")
	f.Set("bd show gc-old --json", `[{"id":"gc-old","status":"closed","issue_type":"session","metadata":{"rig":"demo","template":"bulletfarm.tester"}}]`)
	f.Set("bd show gc-one --json", `[{"id":"gc-one","status":"open","issue_type":"session","metadata":{"rig":"demo","template":"bulletfarm.backend","state":"active","provider":"claude","command":"claude --model fixture-large --effort high"}}]`)
	const launches = "bd list --all --include-ephemeral --limit 0 --type session --id "
	f.Set(launches+"gc-old,gc-one --json", `[{"id":"gc-one","metadata":{"provider":"claude","command":"claude --model fixture-large --effort high"}}]`)
	f.Set(launches+"gc-one --json", `[{"id":"gc-one","metadata":{"provider":"claude","command":"claude --model fixture-large --effort high"}}]`)
	f.Set("--rig demo session list --state active --template bulletfarm.backend --json", `{"sessions":[{"id":"gc-one","rig":"demo","template":"bulletfarm.backend","state":"active"}]}`)
	f.Set("--rig demo session list --state active --json", `{"sessions":[{"id":"gc-one","rig":"demo","template":"bulletfarm.backend","state":"active"}]}`)
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --status in_progress --metadata-field gc.session_id=gc-one --json", "[]")
	f.Set("--rig demo session suspend gc-one --json", `{"ok":true,"action":"suspend","session_id":"gc-one","state":"suspended"}`)
	s := httptest.NewServer(Handler(Options{Source: &livestate.Client{Runner: f, Rig: "demo"}}))
	defer s.Close()
	var list apigen.AgentSessionList
	if code := getJSON(t, s.URL+"/api/v1/agents", &list); code != 200 || len(list.Agents) != 2 {
		t.Fatalf("list %d %+v", code, list)
	}
	if code := getJSON(t, s.URL+"/api/v1/agents?state=active", &list); code != 200 || len(list.Agents) != 1 {
		t.Fatalf("active filter: %d, %+v", code, list)
	}
	if a := list.Agents[0]; a.Model != "fixture-large" || a.ModelSource != apigen.SettingConfigured || a.Effort != "high" || a.EffortSource != apigen.SettingConfigured || a.Provider != "claude" {
		t.Fatalf("launch settings: %+v", a)
	}
	var one apigen.AgentSession
	if code := getJSON(t, s.URL+"/api/v1/agents/gc-one", &one); code != 200 || one.Model != "fixture-large" || one.Effort != "high" {
		t.Fatalf("detail settings: %d %+v", code, one)
	}
	var e apigen.Error
	if code := getJSON(t, s.URL+"/api/v1/agents?state=unknown", &e); code != 400 {
		t.Fatalf("unknown state: %d", code)
	}
	if code := getJSON(t, s.URL+"/api/v1/agents/missing", &e); code != 404 {
		t.Fatalf("absent session: %d", code)
	}
	resp, err := http.Post(s.URL+"/api/v1/agents/gc-old/stop", "application/json", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 409 {
		t.Fatalf("inactive session: %d", resp.StatusCode)
	}
	client := mcp.NewClient(&mcp.Implementation{Name: "test", Version: "1"}, nil)
	ctx := context.Background()
	session, err := client.Connect(ctx, &mcp.StreamableClientTransport{Endpoint: s.URL + "/mcp", HTTPClient: s.Client(), MaxRetries: -1, DisableStandaloneSSE: true}, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer session.Close()
	for _, name := range []string{"list_agents", "get_agent", "stop_agent"} {
		args := map[string]string{}
		if name == "list_agents" {
			args["state"] = "active"
		} else {
			args["id"] = "gc-one"
		}
		result, err := session.CallTool(ctx, &mcp.CallToolParams{Name: name, Arguments: args})
		if err != nil || result.IsError {
			t.Fatalf("%s: %+v %v", name, result, err)
		}
	}
}
