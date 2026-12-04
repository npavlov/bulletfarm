package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

const agentDirectoryCmd = "--rig demo session list --state all --json"
const agentClaimsCmd = "--rig demo bd list --all --include-ephemeral --limit 0 --status in_progress --has-metadata-key gc.session_id --json"
const agentRows = `{"sessions":[
{"id":"gc-1","rig":"demo","template":"bulletfarm.backend","agent_name":"Backend","session_name":"demo-backend","state":"active","worker_dir":"/assigned","work_dir":"/home","created_at":"2026-01-02T03:04:05Z"},
{"id":"gc-2","template":"demo/bulletfarm.tester","alias":"Tests","state":"suspended","last_active":""},
{"id":"gc-3","rig":"other","template":"demo/bulletfarm.backend","state":"active"},
{"id":"gc-4","rig":"demo","template":"other/bulletfarm.backend","state":"active"},
{"id":"gc-5","rig":"demo","template":"core.worker","state":"active"},
{"id":"gc-6","template":"bulletfarm.tester","state":"active"},
{"id":"gc-7","rig":"demo","template":"bulletfarm.solo","state":"active","closed":true}]}`

// Register the native city-store lookup and the narrowed live projection for each fixture.
func fakeAgentSessions(t *testing.T, f *gcexec.Fake, raw string) {
	t.Helper()
	var rows struct{ Sessions []map[string]any }
	if err := json.Unmarshal([]byte(raw), &rows); err != nil {
		t.Fatal(err)
	}
	for _, row := range rows.Sessions {
		id := row["id"].(string)
		status := "open"
		if row["closed"] == true || row["state"] == "closed" {
			status = "closed"
		}
		b, err := json.Marshal([]any{map[string]any{"id": id, "issue_type": "session", "status": status, "metadata": row}})
		if err != nil {
			t.Fatal(err)
		}
		f.Set("bd show "+id+" --json", string(b))
		f.Set("--rig demo session list --state "+row["state"].(string)+" --template "+row["template"].(string)+" --json", raw)
	}
}

func TestAgentDirectoryScopeClaimsAndStableIdentity(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(agentDirectoryCmd, agentRows)
	fakeAgentSessions(t, f, agentRows)
	f.Set(agentClaimsCmd, `[{"id":"old","status":"closed","metadata":{"gc.session_id":"gc-1","bf.run_id":"prior"}},{"id":"iteration-2","status":"in_progress","metadata":{"gc.session_id":"gc-1","gc.step_id":"implement","gc.root_bead_id":"root-2"}}]`)
	const related = "--rig demo bd list --all --include-ephemeral --limit 0 --id "
	f.Set(related+"root-2 --json", `[{"id":"root-2","metadata":{"gc.drain_member_id":"member-2"}}]`)
	f.Set(related+"member-2 --json", `[{"id":"member-2","metadata":{"bf.run_id":"r-one","bf.unit_id":"storage"}}]`)
	c := Client{Runner: f, Rig: "demo"}
	all, err := c.ListAgents(context.Background(), "")
	if err != nil || len(all) != 3 {
		t.Fatalf("list: %+v %v", all, err)
	}
	first := all[0]
	if first.Id != "gc-1" || first.Role != "backend" || first.WorkDir != "/assigned" || first.Name != "Backend" || first.RunId != "r-one" || first.UnitId != "storage" || first.BeadId != "iteration-2" || first.CreatedAt == nil {
		t.Fatalf("first: %+v", first)
	}
	detail, err := c.GetAgent(context.Background(), "gc-2")
	if err != nil || detail.Role != "tester" || detail.Name != "Tests" || detail.State != "suspended" || detail.LastActiveAt != nil {
		t.Fatalf("detail: %+v %v", detail, err)
	}
}

func TestStopOnlyVerifiedActiveRigSession(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(agentDirectoryCmd, agentRows)
	fakeAgentSessions(t, f, agentRows)
	const stop = "--rig demo session suspend gc-1 --json"
	f.Set(stop, `{"ok":true,"action":"suspend","state":"suspended","session_id":"gc-1"}`)
	c := Client{Runner: f, Rig: "demo"}
	for id, want := range map[string]error{"Backend": ErrNotFound, "--help": ErrNotFound, "gc-2": ErrAgentInactive, "gc-3": ErrNotFound, "gc-4": ErrNotFound, "gc-5": ErrNotFound, "gc-7": ErrAgentInactive} {
		if _, err := c.StopAgent(context.Background(), id); !errors.Is(err, want) {
			t.Fatalf("%s: %v", id, err)
		}
	}
	for _, call := range f.Calls() {
		if !strings.HasPrefix(call, "bd show ") && !strings.Contains(call, " --template ") {
			t.Fatalf("unexpected mutation: %s", call)
		}
	}
	got, err := c.StopAgent(context.Background(), "gc-1")
	if err != nil || got.Id != "gc-1" || got.State != "suspended" || !slices.Contains(f.Calls(), stop) {
		t.Fatalf("%+v, %v", got, err)
	}
	f.Set(stop, `{"ok":true,"action":"suspend","state":"suspended","session_id":"gc-2"}`)
	if _, err = c.StopAgent(context.Background(), "gc-1"); err == nil {
		t.Fatal("accepted suspension of another session")
	}
}

func TestAgentDirectoryResolvesOnlyAnUnambiguousRig(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("rig list --json", `{"rigs":[{"name":"hq","hq":true},{"name":"demo"}]}`)
	f.Set(agentDirectoryCmd, `{"sessions":[]}`)
	c := Client{Runner: f}
	agents, err := c.ListAgents(context.Background(), "")
	if err != nil || agents == nil || len(agents) != 0 {
		t.Fatalf("empty sole rig: %+v %v", agents, err)
	}
	f.Set("rig list --json", `{"rigs":[{"name":"demo"},{"name":"other"}]}`)
	if _, err := c.StopAgent(context.Background(), "gc-one"); err == nil {
		t.Fatal("suspended with an ambiguous rig")
	}
}

func TestSelectedSessionReadsExactBeadAndClaim(t *testing.T) {
	f := gcexec.NewFake()
	c := Client{Runner: f, Rig: "demo"}
	f.Set("bd show sess --json", `[{"id":"sess","issue_type":"session","status":"open","metadata":{"template":"demo/bulletfarm.backend","state":"awake"}}]`)
	const scoped = "--rig demo session list --state active --template demo/bulletfarm.backend --json"
	f.Set(scoped, `{"sessions":[{"id":"sess","template":"demo/bulletfarm.backend","state":"active"}]}`)
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --status in_progress --metadata-field gc.session_id=sess --json", `[{"id":"step","status":"in_progress","metadata":{"gc.session_id":"sess","bf.run_id":"run"}}]`)
	detail, err := c.GetAgent(t.Context(), "sess")
	if err != nil || detail.RunId != "run" || detail.BeadId != "step" {
		t.Fatalf("agent %+v: %v", detail, err)
	}
	f.Set(scoped, `{"sessions":[{"id":"sess","template":"demo/bulletfarm.backend","state":"asleep"}]}`)
	if _, err := c.StopAgent(t.Context(), "sess"); !errors.Is(err, ErrAgentInactive) {
		t.Fatalf("stale active record allowed: %v", err)
	}
	f.Set("bd show sess --json", `{"id":"another","issue_type":"session","metadata":{"template":"demo/bulletfarm.backend","state":"active"}}`)
	if _, err := c.GetAgent(t.Context(), "sess"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("wrong ID accepted: %v", err)
	}
}

func TestAsleepFilterIncludesDormantRuntimeAfterNativeProbe(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("--rig demo session list --state asleep,active --json", `{"sessions":[{"id":"live","template":"demo/bulletfarm.backend","state":"active"},{"id":"sleeping","template":"demo/bulletfarm.backend","state":"asleep"}]}`)
	got, err := (&Client{Runner: f, Rig: "demo"}).ListAgents(t.Context(), "asleep")
	if err != nil || len(got) != 1 || got[0].Id != "sleeping" {
		t.Fatalf("filtered list: %+v, %v", got, err)
	}
}
