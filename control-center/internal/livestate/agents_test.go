package livestate

import (
	"context"
	"errors"
	"slices"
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

func TestAgentDirectoryScopeClaimsAndStableIdentity(t *testing.T) {
	f := gcexec.NewFake()
	f.Set(agentDirectoryCmd, agentRows)
	f.Set(agentClaimsCmd, `[{"id":"old","status":"closed","metadata":{"gc.session_id":"gc-1","bf.run_id":"prior"}},{"id":"iteration-2","status":"in_progress","metadata":{"gc.session_id":"gc-1","gc.step_id":"implement","gc.root_bead_id":"root-2"}}]`)
	const related = "--rig demo bd list --all --include-ephemeral --limit 0 --id "
	f.Set(related+"root-2 --json", `[{"id":"root-2","metadata":{"gc.drain_member_id":"member-2"}}]`)
	f.Set(related+"member-2 --json", `[{"id":"member-2","metadata":{"bf.run_id":"r-one","bf.unit_id":"storage"}}]`)
	c := Client{Runner: f, Rig: "demo"}
	all, err := c.ListAgents(context.Background())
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
	const stop = "--rig demo session suspend gc-1 --json"
	f.Set(stop, `{"ok":true,"action":"suspend","state":"suspended","session_id":"gc-1"}`)
	c := Client{Runner: f, Rig: "demo"}
	for id, want := range map[string]error{"Backend": ErrNotFound, "--help": ErrNotFound, "gc-2": ErrAgentInactive, "gc-3": ErrNotFound, "gc-4": ErrNotFound, "gc-5": ErrNotFound, "gc-7": ErrAgentInactive} {
		if _, err := c.StopAgent(context.Background(), id); !errors.Is(err, want) {
			t.Fatalf("%s: %v", id, err)
		}
	}
	for _, call := range f.Calls() {
		if call != agentDirectoryCmd {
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
	agents, err := c.ListAgents(context.Background())
	if err != nil || agents == nil || len(agents) != 0 {
		t.Fatalf("empty sole rig: %+v %v", agents, err)
	}
	f.Set("rig list --json", `{"rigs":[{"name":"demo"},{"name":"other"}]}`)
	if _, err := c.StopAgent(context.Background(), "gc-one"); err == nil {
		t.Fatal("suspended with an ambiguous rig")
	}
}
