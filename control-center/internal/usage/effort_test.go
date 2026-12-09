package usage

import (
	"context"
	"strings"
	"testing"
)

func TestClaudeRecordsEffortPerResponse(t *testing.T) {
	transcript := strings.NewReader(`{"type":"api-request","params":{"model":"fixture-large","output_config":{"effort":"medium"}}}
{"type":"assistant","timestamp":"2026-01-01T01:00:00Z","effort":"high","perTurnEffort":"high","message":{"id":"own","model":"fixture-large","usage":{"input_tokens":3}}}
{"type":"assistant","timestamp":"2026-01-01T01:00:01Z","message":{"id":"requested","model":"fixture-large","usage":{"input_tokens":2}}}
{"type":"api-request","params":{"model":"fixture-large"}}
{"type":"assistant","timestamp":"2026-01-01T01:00:02Z","message":{"id":"none","model":"fixture-large","usage":{"input_tokens":1}}}
{"type":"assistant","timestamp":"2026-01-01T01:00:03Z","effort":" MAX ","message":{"id":"upper","model":"fixture-large","usage":{"input_tokens":1}}}
{"type":"assistant","timestamp":"2026-01-01T01:00:04Z","effort":"not a level!","message":{"id":"odd","model":"fixture-large","usage":{"input_tokens":1}}}`)
	records, err := readClaude(context.Background(), transcript, session{ID: "s", Provider: "claude", Template: "demo/bulletfarm.tester"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]string{"own": "high", "requested": "medium", "none": "", "upper": "max", "odd": ""}
	if len(records) != len(want) {
		t.Fatalf("records: %+v", records)
	}
	for _, r := range records {
		if r.Effort != want[r.SourceRef] {
			t.Errorf("%s: effort %q, want %q", r.SourceRef, r.Effort, want[r.SourceRef])
		}
	}
}

func TestCodexRecordsTurnEffort(t *testing.T) {
	rollout := strings.NewReader(`{"timestamp":"2026-01-01T01:00:00Z","type":"turn_context","payload":{"model":"fixture-codex","effort":"high"}}
{"timestamp":"2026-01-01T01:00:01Z","type":"token_usage_record","payload":{"response_id":"a","usage":{"input_tokens":5,"output_tokens":1}}}
{"timestamp":"2026-01-01T01:01:00Z","type":"turn_context","payload":{"model":"fixture-codex","reasoning_effort":"low"}}
{"timestamp":"2026-01-01T01:01:01Z","type":"token_usage_record","payload":{"response_id":"b","usage":{"input_tokens":5,"output_tokens":1}}}
{"timestamp":"2026-01-01T01:02:00Z","type":"turn_context","payload":{"model":"fixture-codex"}}
{"timestamp":"2026-01-01T01:02:01Z","type":"token_usage_record","payload":{"response_id":"c","usage":{"input_tokens":5,"output_tokens":1}}}`)
	records, err := readCodex(context.Background(), rollout, session{ID: "s", Provider: "codex", Template: "demo/bulletfarm.solo"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]string{"response-a": "high", "response-b": "low", "response-c": ""}
	if len(records) != len(want) {
		t.Fatalf("records: %+v", records)
	}
	for _, r := range records {
		if r.Effort != want[r.SourceRef] || r.Model != "fixture-codex" {
			t.Errorf("%s: model %q effort %q, want effort %q", r.SourceRef, r.Model, r.Effort, want[r.SourceRef])
		}
	}
}
