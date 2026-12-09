package usage

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/klauspost/compress/zstd"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func TestImportCodexPrefersResponseUsageAndPreservesGaps(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	s, err := store.Open(ctx, filepath.Join(dir, "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	transcript := filepath.Join(dir, "codex.jsonl")
	data := `{"timestamp":"2026-01-01T00:00:00Z","type":"turn_context","payload":{"model":"codex-fixture"}}
{"timestamp":"2026-01-01T01:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":999,"cached_input_tokens":999,"output_tokens":999}}}}
{"timestamp":"2026-01-01T01:00:01Z","type":"token_usage_record","payload":{"response_id":"resp-one","usage":{"input_tokens":20,"cached_input_tokens":5,"output_tokens":3}}}
{"timestamp":"2026-01-01T02:00:00Z","type":"token_usage_record","payload":{"response_id":"resp-compact","usage":{"input_tokens":7,"cached_input_tokens":0,"output_tokens":1}}}
{"timestamp":"2026-01-01T03:00:00Z","type":"token_usage_record","payload":{"response_id":"resp-retry","usage":{"input_tokens":11,"cached_input_tokens":2,"cache_write_input_tokens":4,"output_tokens":6}}}
{"timestamp":"2026-01-01T03:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":38,"output_tokens":10},"last_token_usage":{"input_tokens":1000,"output_tokens":1000}}}}
{"timestamp":"2026-01-01T04:00:00Z","type":"token_usage_record",`
	if err := os.WriteFile(transcript, []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	f := gcexec.NewFake()
	f.Set("session list --state all --json", `{"_cache_age_s":0,"sessions":[{"id":"codex-session","rig":"demo","provider":"codex","template":"demo/bulletfarm.backend"},{"id":"personal","provider":"codex","template":"unrelated"}]}`)
	f.Set(sessionBeadsCmd, `[]`)
	log, _ := json.Marshal(map[string]any{"ok": true, "transcript_path": transcript})
	f.Set("session logs codex-session --tail 1 --json", string(log))
	f.Set("--rig demo bd list --all --include-ephemeral --limit 0 --has-metadata-key gc.session_id --json", `[
		{"id":"attempt-one","closed_at":"2026-01-01T01:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T00:10:00Z","gc.session_id":"codex-session","bf.run_id":"r1","bf.unit_id":"storage","bf.tier":"cheap"}},
		{"id":"attempt-retry","closed_at":"2026-01-01T03:30:00Z","metadata":{"gc.claimed_at":"2026-01-01T02:30:00Z","gc.session_id":"codex-session","bf.run_id":"r1","bf.unit_id":"storage","bf.tier":"cheap"}},
		{"id":"attempt-silent","metadata":{"gc.claimed_at":"2026-01-01T04:30:00Z","gc.session_id":"codex-session","bf.run_id":"r1","bf.unit_id":"storage","bf.tier":"cheap"}}]`)
	for i := 0; i < 2; i++ {
		if err := Import(ctx, f, "demo", s); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		"SELECT COUNT(*) FROM token_usage WHERE harness='codex'",
		"SELECT COUNT(*) FROM token_usage WHERE source_ref='response-resp-one' AND attempt_id='attempt-one' AND run_id='r1' AND unit_id='storage' AND input_tokens=15 AND cache_read_tokens=5 AND output_tokens=3",
		"SELECT COUNT(*) FROM token_usage WHERE source_ref='response-resp-compact' AND run_id='' AND attempt_id='' AND input_tokens=7",
		"SELECT COUNT(*) FROM token_usage WHERE source_ref='response-resp-retry' AND attempt_id='attempt-retry' AND input_tokens=9 AND cache_read_tokens=2 AND cache_write_tokens=4",
		"SELECT COUNT(*) FROM usage_attempts",
		"SELECT COUNT(*) FROM token_usage WHERE input_tokens>=999 OR output_tokens>=999",
	} {
		var n int
		want := 1
		if strings.Contains(q, "FROM token_usage WHERE harness") || strings.HasSuffix(q, "FROM usage_attempts") {
			want = 3
		}
		if strings.Contains(q, ">=999") {
			want = 0
		}
		if err := s.DB.QueryRow(q).Scan(&n); err != nil || n != want {
			t.Fatalf("%s: got %d want %d: %v", q, n, want, err)
		}
	}
}

func TestCodexTokenCountFallbackAndCompressedRollout(t *testing.T) {
	ctx := context.Background()
	plain := `{"timestamp":"2026-01-01T00:00:00Z","type":"turn_context","payload":{"model":"old-codex"}}
{"timestamp":"2026-01-01T01:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":40,"output_tokens":8},"last_token_usage":{"input_tokens":10,"cached_input_tokens":4,"output_tokens":2}}}}
{"timestamp":"2026-01-01T01:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":112,"cached_input_tokens":44,"output_tokens":11},"last_token_usage":{"input_tokens":12,"cached_input_tokens":4,"output_tokens":3}}}}`
	for _, compressed := range []bool{false, true} {
		var source bytes.Buffer
		source.WriteString(plain)
		if compressed {
			var encoded bytes.Buffer
			writer, err := zstd.NewWriter(&encoded)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := writer.Write(source.Bytes()); err != nil {
				t.Fatal(err)
			}
			if err := writer.Close(); err != nil {
				t.Fatal(err)
			}
			source = encoded
		}
		records, err := readCodex(ctx, &source, session{ID: "old", Provider: "codex", Template: "bulletfarm.tester"}, nil)
		if err != nil {
			t.Fatal(err)
		}
		if len(records) != 2 || records[0].Input != 6 || records[0].CacheRead != 4 || records[0].Output != 2 || records[1].Input != 8 || records[1].Output != 3 {
			t.Fatalf("compressed=%t: %+v", compressed, records)
		}
		for _, record := range records {
			if record.Role != "tester" || record.Tier != "" || record.RunID != "" || record.Model != "old-codex" {
				t.Fatalf("unattributed record changed: %+v", record)
			}
		}
	}
}

func TestCodexRejectsImpossibleCounters(t *testing.T) {
	input := `{"timestamp":"2026-01-01T01:00:00Z","type":"token_usage_record","payload":{"response_id":"bad","usage":{"input_tokens":1,"cached_input_tokens":2}}}`
	_, err := readCodex(context.Background(), strings.NewReader(input), session{ID: "s", Provider: "codex"}, nil)
	if err == nil {
		t.Fatal("cached input larger than total input was accepted")
	}
}

func TestAttemptValidation(t *testing.T) {
	s, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	now := time.Now()
	err = s.RecordAttempts(context.Background(), []store.UsageAttempt{{ID: "a", SessionID: "s", ClaimedAt: now, ClosedAt: now.Add(-time.Second)}})
	if err == nil {
		t.Fatal("attempt closed before it was claimed")
	}
}
