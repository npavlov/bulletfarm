package usage

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestImportClaudeReusedSession(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	s, err := store.Open(ctx, filepath.Join(dir, "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	transcript := filepath.Join(dir, "demo.jsonl")
	data := `{"type":"user","message":{"content":"irrelevant"}}
{"type":"assistant","timestamp":"2026-01-01T01:00:00Z","message":{"id":"first","model":"demo","usage":{"input_tokens":4,"output_tokens":1}}}
{"type":"assistant","timestamp":"2026-01-01T01:00:01Z","message":{"id":"first","model":"demo","usage":{"input_tokens":4,"output_tokens":5,"cache_creation_input_tokens":3,"cache_creation":{"ephemeral_5m_input_tokens":1,"ephemeral_1h_input_tokens":2}}}}
{"type":"assistant","timestamp":"2026-01-01T02:00:00Z","message":{"id":"gap","model":"demo","usage":{"input_tokens":2}}}
{"type":"assistant","timestamp":"2026-01-01T03:00:00Z","message":{"id":"second","model":"demo","usage":{"cache_read_input_tokens":4}}}
{"type":"assistant",`
	if err := os.WriteFile(transcript, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[{"id":"s","rig":"demo","provider":"claude","template":"demo/bulletfarm.implementer"},{"id":"other","provider":"claude","template":"unrelated"}]}`)
	f.Set(sessionBeadsCmd, `[]`)
	log, _ := json.Marshal(map[string]any{"ok": true, "transcript_path": transcript})
	f.Set("session logs s --tail 1 --json", string(log))
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json", `[
	{"closed_at":"2026-01-01T01:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:10:00Z","gc.session_id":"s","bf.run_id":"r1","bf.unit_id":"storage","bf.tier":"cheap"}},
	{"metadata":{"gc.claimed_at":"2026-01-01T02:30:00Z","gc.session_id":"s","bf.run_id":"r2","bf.unit_id":"search","bf.tier":"cheap"}}]`)
	for i := 0; i < 2; i++ {
		if err := ImportClaude(ctx, f, "demo", s); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		"SELECT COUNT(*) FROM token_usage WHERE run_id='r1' AND unit_id='storage' AND input_tokens=4 AND output_tokens=5 AND cache_write_tokens=3 AND cache_write_1h_tokens=2",
		"SELECT COUNT(*) FROM token_usage WHERE run_id='r2' AND unit_id='search' AND cache_read_tokens=4",
		"SELECT COUNT(*) FROM token_usage WHERE run_id='' AND source_ref='gap' AND input_tokens=2 AND cache_write_1h_tokens IS NULL",
	} {
		var n int
		if err := s.DB.QueryRow(q).Scan(&n); err != nil || n != 1 {
			t.Fatalf("%s: %d %v", q, n, err)
		}
	}
}

func TestSpecialistClaimFollowsNativeDrainMember(t *testing.T) {
	ctx := context.Background()
	runner := gcexec.NewFake()
	list := "--rig example bd list --all --include-ephemeral --limit 0 "
	runner.Set(list+"--has-metadata-key gc.session_id --json", `[
	  {"id":"attempt-first","closed_at":"2026-01-01T02:00:00Z","metadata":{"gc.session_id":"worker","gc.claimed_at":"2026-01-01T01:00:00Z","gc.step_id":"implement","gc.root_bead_id":"root-a"}},
	  {"id":"attempt-second","metadata":{"gc.session_id":"worker","gc.claimed_at":"2026-01-01T03:00:00Z","gc.step_id":"implement","gc.root_bead_id":"root-b","bf.run_id":"run-b"}}
	]`)
	runner.Set(list+"--id root-a,root-b --json", `[
	  {"id":"root-a","metadata":{"gc.kind":"workflow","gc.drain_member_id":"member-a"}},
	  {"id":"root-b","metadata":{"gc.kind":"workflow","gc.drain_member_id":"member-b"}}
	]`)
	runner.Set(list+"--id member-a,member-b --json", `[
	  {"id":"member-a","metadata":{"bf.run_id":"run-a","bf.unit_id":"data"}},
	  {"id":"member-b","metadata":{"bf.run_id":"run-b","bf.unit_id":"search"}}
	]`)
	claims, err := loadClaims(ctx, runner, "example")
	if err != nil {
		t.Fatal(err)
	}
	transcript := strings.NewReader(`{"type":"assistant","timestamp":"2026-01-01T01:15:00Z","message":{"id":"one","model":"fixture","usage":{"input_tokens":7}}}
{"type":"assistant","timestamp":"2026-01-01T02:15:00Z","message":{"id":"gap","model":"fixture","usage":{"input_tokens":2}}}
{"type":"assistant","timestamp":"2026-01-01T03:15:00Z","message":{"id":"two","model":"fixture","usage":{"input_tokens":5}}}`)
	records, err := readClaude(ctx, transcript, session{ID: "worker", Template: "example/bulletfarm.security"}, claims["worker"])
	if err != nil {
		t.Fatal(err)
	}
	if len(records) != 3 || records[0].RunID != "run-a" || records[0].UnitID != "data" || records[0].Role != "security" || records[0].Tier != "cheap" ||
		records[1].RunID != "" || records[1].UnitID != "" || records[2].RunID != "run-b" || records[2].UnitID != "search" {
		t.Fatalf("unexpected specialist accounting: %+v", records)
	}
}
