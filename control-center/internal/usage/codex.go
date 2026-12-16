package usage

import (
	"bufio"
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/klauspost/compress/zstd"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

var zstdMagic = []byte{0x28, 0xb5, 0x2f, 0xfd}

type codexUsage struct {
	Input      int64 `json:"input_tokens"`
	Cached     int64 `json:"cached_input_tokens"`
	CacheWrite int64 `json:"cache_write_input_tokens"`
	Output     int64 `json:"output_tokens"`
}

type codexEvent struct {
	Timestamp string
	Type      string
	Source    string
	Payload   struct {
		Type            string
		Model           string
		Effort          string
		ReasoningEffort string `json:"reasoning_effort"`
		ResponseID      string `json:"response_id"`
		Usage           *codexUsage
		Info            struct {
			Last *codexUsage `json:"last_token_usage"`
		}
	}
}

// readCodex accepts plain and zstd-compressed rollout JSONL. Newer Codex
// versions write one token_usage_record per API response, including automatic
// compaction. Older versions expose only token_count's per-turn delta. Never
// add cumulative total_token_usage: replaying it would count earlier turns
// again. Conversation payloads are decoded only for these accounting fields.
func readCodex(ctx context.Context, src io.Reader, s session, claims []assignment) ([]store.UsageRecord, error) {
	buffered := bufio.NewReader(src)
	magic, err := buffered.Peek(len(zstdMagic))
	if err != nil && err != io.EOF {
		return nil, err
	}
	var reader io.Reader = buffered
	if bytes.Equal(magic, zstdMagic) {
		compressed, err := zstd.NewReader(buffered)
		if err != nil {
			return nil, fmt.Errorf("open compressed Codex rollout: %w", err)
		}
		defer compressed.Close()
		reader = compressed
	}

	var direct, fallback []store.UsageRecord
	model, effort := "", ""
	lines := bufio.NewReader(reader)
	for line := 1; ; line++ {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		b, readErr := lines.ReadBytes('\n')
		atEnd := readErr == io.EOF
		if readErr != nil && !atEnd {
			return nil, readErr
		}
		if len(b) == 0 && atEnd {
			break
		}
		var event codexEvent
		if err := json.Unmarshal(b, &event); err != nil {
			if atEnd && !json.Valid(b) {
				break // an active writer may be midway through its final record
			}
			return nil, fmt.Errorf("invalid Codex rollout JSON on line %d", line)
		}
		if event.Type == "turn_context" {
			if event.Payload.Model != "" {
				model = event.Payload.Model
			}
			// Each turn records the effort it runs with; a turn without one
			// leaves the effort unrecorded rather than carrying the last.
			effort = effortLevel(cmp.Or(event.Payload.Effort, event.Payload.ReasoningEffort))
		}
		var usage *codexUsage
		var records *[]store.UsageRecord
		sourceRef := ""
		switch {
		case event.Source == "parent_rollout":
			// A fork copies its parent's history. The parent's own gc session
			// remains responsible for those observations.
		case event.Type == "token_usage_record" && event.Payload.Usage != nil:
			usage = event.Payload.Usage
			records = &direct
			sourceRef = event.Payload.ResponseID
			if sourceRef == "" {
				sourceRef = "line-" + strconv.Itoa(line)
			} else {
				sourceRef = "response-" + sourceRef
			}
		case (event.Type == "event_msg" && event.Payload.Type == "token_count") || event.Type == "token_count":
			usage = event.Payload.Info.Last
			records = &fallback
			sourceRef = "token_count-" + strconv.Itoa(line)
		}
		if usage == nil {
			if atEnd {
				break
			}
			continue
		}
		record, err := codexRecord(s, model, sourceRef, event.Timestamp, *usage)
		if err != nil {
			return nil, fmt.Errorf("read Codex rollout line %d: %w", line, err)
		}
		record.Effort = effort
		record.Role = strings.TrimPrefix(path.Base(s.Template), "bulletfarm.")
		attribute(&record, claims)
		*records = append(*records, record)
		if atEnd {
			break
		}
	}
	if len(direct) > 0 {
		return direct, nil
	}
	return fallback, nil
}

func codexRecord(s session, model, sourceRef, timestamp string, usage codexUsage) (store.UsageRecord, error) {
	at, err := time.Parse(time.RFC3339Nano, timestamp)
	if err != nil {
		return store.UsageRecord{}, fmt.Errorf("invalid timestamp: %w", err)
	}
	if usage.Input < 0 || usage.Cached < 0 || usage.CacheWrite < 0 || usage.Output < 0 || usage.Cached > usage.Input {
		return store.UsageRecord{}, errors.New("invalid token counts")
	}
	return store.UsageRecord{SessionID: s.ID, SourceRef: sourceRef, Harness: "codex", Provider: s.Provider, Model: model,
		Input: usage.Input - usage.Cached, Output: usage.Output, CacheRead: usage.Cached, CacheWrite: usage.CacheWrite, OccurredAt: at}, nil
}
