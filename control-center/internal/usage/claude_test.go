package usage

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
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
{"type":"assistant","timestamp":"2026-01-01T01:00:01Z","message":{"id":"first","model":"demo","usage":{"input_tokens":4,"output_tokens":5,"cache_creation_input_tokens":3}}}
{"type":"assistant","timestamp":"2026-01-01T02:00:00Z","message":{"id":"gap","model":"demo","usage":{"input_tokens":2}}}
{"type":"assistant","timestamp":"2026-01-01T03:00:00Z","message":{"id":"second","model":"demo","usage":{"cache_read_input_tokens":4}}}
{"type":"assistant",`
	if err := os.WriteFile(transcript, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"ok":true,"sessions":[{"id":"s","rig":"demo","provider":"claude","template":"demo/bulletfarm.implementer"},{"id":"other","provider":"claude","template":"unrelated"}]}`)
	log, _ := json.Marshal(map[string]any{"ok": true, "transcript_path": transcript})
	f.Set("session logs s --tail 1 --json", string(log))
	f.Set("--rig demo bd list --all --limit 0 --has-metadata-key gc.session_id --json", `[
	{"closed_at":"2026-01-01T01:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:10:00Z","gc.session_id":"s","bf.run_id":"r1","bf.unit_id":"storage","bf.tier":"cheap"}},
	{"metadata":{"gc.claimed_at":"2026-01-01T02:30:00Z","gc.session_id":"s","bf.run_id":"r2","bf.unit_id":"search","bf.tier":"cheap"}}]`)
	for i := 0; i < 2; i++ {
		if err := ImportClaude(ctx, f, "demo", s); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		"SELECT COUNT(*) FROM token_usage WHERE run_id='r1' AND unit_id='storage' AND input_tokens=4 AND output_tokens=5 AND cache_write_tokens=3",
		"SELECT COUNT(*) FROM token_usage WHERE run_id='r2' AND unit_id='search' AND cache_read_tokens=4",
		"SELECT COUNT(*) FROM token_usage WHERE run_id='' AND source_ref='gap' AND input_tokens=2",
	} {
		var n int
		if err := s.DB.QueryRow(q).Scan(&n); err != nil || n != 1 {
			t.Fatalf("%s: %d %v", q, n, err)
		}
	}
}
