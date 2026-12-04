// Package usage imports accounting fields from transcripts of Bullet Farm
// sessions identified by gc. Conversation text is never stored.
package usage

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type session struct{ ID, Template, Provider, Rig string }
type claim struct {
	Metadata map[string]json.RawMessage
	Closed   string `json:"closed_at"`
}

func (c claim) value(key string) string {
	var s string
	_ = json.Unmarshal(c.Metadata[key], &s)
	return s
}

type assignment struct {
	since, until    time.Time
	run, unit, tier string
}

func loadClaims(ctx context.Context, r gcexec.Runner, rig string) (map[string][]assignment, error) {
	var args []string
	if rig != "" {
		args = append(args, "--rig", rig)
	}
	out, err := r.Run(ctx, append(args, "bd", "list", "--all", "--limit", "0", "--has-metadata-key", "gc.session_id", "--json")...)
	if err != nil {
		return nil, err
	}
	var claims []claim
	if err = json.Unmarshal(out, &claims); err != nil {
		return nil, err
	}
	bySession := make(map[string][]assignment)
	for _, c := range claims {
		start, err := time.Parse(time.RFC3339Nano, c.value("gc.claimed_at"))
		if err != nil {
			continue
		}
		end := time.Time{}
		if c.Closed != "" {
			end, err = time.Parse(time.RFC3339Nano, c.Closed)
			if err != nil {
				continue
			}
		}
		id := c.value("gc.session_id")
		bySession[id] = append(bySession[id], assignment{start, end, c.value("bf.run_id"), c.value("bf.unit_id"), c.value("bf.tier")})
	}
	return bySession, nil
}

// ImportClaude resolves transcripts from the gc session store, not the
// user's global list of personal chats. Each session is independently
// committed so a missing archived transcript cannot starve newer sessions.
func ImportClaude(ctx context.Context, r gcexec.Runner, rig string, st *store.Store) error {
	out, err := r.Run(ctx, "session", "list", "--state", "all", "--json")
	if err != nil {
		return err
	}
	var list struct {
		OK       bool
		Sessions []session
	}
	if err = json.Unmarshal(out, &list); err != nil {
		return err
	}
	if !list.OK {
		return errors.New("session list did not succeed")
	}
	var owned []session
	for _, s := range list.Sessions {
		if s.Provider == "claude" && strings.HasPrefix(path.Base(s.Template), "bulletfarm.") && (rig == "" || s.Rig == rig) {
			owned = append(owned, s)
		}
	}
	if len(owned) == 0 {
		return nil
	}
	// Claims are rig-scoped; a city can contain several independent stores.
	claimsByRig := map[string]map[string][]assignment{}
	var failures []error
	for _, s := range owned {
		if err := ctx.Err(); err != nil {
			return err
		}
		claims, known := claimsByRig[s.Rig]
		if !known {
			claims, err = loadClaims(ctx, r, s.Rig)
			if err != nil {
				failures = append(failures, fmt.Errorf("claims for rig %s: %w", s.Rig, err))
			}
			claimsByRig[s.Rig] = claims
		}
		if err := importSession(ctx, r, s, claims[s.ID], st); err != nil {
			failures = append(failures, fmt.Errorf("session %s: %w", s.ID, err))
		}
	}
	return errors.Join(failures...)
}

func importSession(ctx context.Context, r gcexec.Runner, s session, claims []assignment, st *store.Store) error {
	out, err := r.Run(ctx, "session", "logs", s.ID, "--tail", "1", "--json")
	if err != nil {
		return err
	}
	var log struct {
		OK   bool
		Path string `json:"transcript_path"`
	}
	if err = json.Unmarshal(out, &log); err != nil {
		return err
	}
	if !log.OK || !filepath.IsAbs(log.Path) {
		return errors.New("gc did not identify the transcript")
	}
	f, err := os.Open(log.Path)
	if err != nil {
		return err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errors.New("expected a regular transcript file")
	}
	records, err := readClaude(ctx, io.LimitReader(f, info.Size()), s, claims)
	if err != nil {
		return err
	}
	return st.RecordUsage(ctx, records)
}

func readClaude(ctx context.Context, src io.Reader, s session, claims []assignment) ([]store.UsageRecord, error) {
	reader := bufio.NewReader(src)
	var records []store.UsageRecord
	role := strings.TrimPrefix(path.Base(s.Template), "bulletfarm.")
	for line := 1; ; line++ {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		b, err := reader.ReadBytes('\n')
		atEnd := err == io.EOF
		if err != nil && !atEnd {
			return nil, err
		}
		if len(b) == 0 && atEnd {
			break
		}
		var event struct {
			Type, Timestamp string
			Message         struct {
				ID, Model string
				Usage     *struct {
					Input  int64 `json:"input_tokens"`
					Output int64 `json:"output_tokens"`
					Read   int64 `json:"cache_read_input_tokens"`
					Write  int64 `json:"cache_creation_input_tokens"`
				}
			}
		}
		if err = json.Unmarshal(b, &event); err != nil {
			// An active writer may be midway through its final record.
			if atEnd && !json.Valid(b) {
				break
			}
			return nil, fmt.Errorf("invalid transcript JSON on line %d", line)
		}
		if u := event.Message.Usage; event.Type == "assistant" && u != nil && event.Message.Model != "<synthetic>" {
			at, err := time.Parse(time.RFC3339Nano, event.Timestamp)
			if err != nil {
				return nil, fmt.Errorf("invalid timestamp on line %d", line)
			}
			record := store.UsageRecord{SessionID: s.ID, SourceRef: event.Message.ID, Role: role, Harness: "claude", Provider: s.Provider, Model: event.Message.Model,
				Input: u.Input, Output: u.Output, CacheRead: u.Read, CacheWrite: u.Write, OccurredAt: at}
			var active *assignment
			for i := range claims {
				a := &claims[i]
				if at.Before(a.since) || (!a.until.IsZero() && at.After(a.until)) {
					continue
				}
				if active != nil {
					active = nil
					break
				}
				active = a
			}
			if active != nil {
				record.RunID, record.UnitID, record.Tier = active.run, active.unit, active.tier
			}
			records = append(records, record)
		}
		if atEnd {
			break
		}
	}
	return records, nil
}
