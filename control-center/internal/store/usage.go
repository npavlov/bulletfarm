package store

import (
	"context"
	"fmt"
	"time"
)

// UsageRecord is one model response in a harness session. SourceRef is the
// stable response ID. Counters describe this response, not session totals.
type UsageRecord struct {
	SessionID, SourceRef                                string
	RunID, UnitID, Role, Harness, Provider, Model, Tier string
	AttemptID                                           string
	Input, Output, CacheRead, CacheWrite                int64
	OccurredAt                                          time.Time
}

// UsageAttempt is one claimed iteration in a harness session. Its timestamps
// are the observable bounds used for handoff and execution duration reports.
type UsageAttempt struct {
	ID, SessionID, RunID, UnitID, Role, Tier string
	ClaimedAt                                time.Time
	ClosedAt                                 time.Time
}

// RecordUsage applies the observations for a transcript in one transaction.
// A replay may add assignment metadata that was unavailable to an earlier
// import. Empty assignment fields must not erase a known attribution.
func (s *Store) RecordUsage(ctx context.Context, records []UsageRecord) error {
	if len(records) == 0 {
		return nil
	}
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stmt, err := tx.PrepareContext(ctx, `INSERT INTO token_usage
		(session_id,source_ref,run_id,unit_id,role,harness,provider,model,tier,attempt_id,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,occurred_at)
		VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(session_id,source_ref) DO UPDATE SET
		run_id=COALESCE(NULLIF(excluded.run_id,''),token_usage.run_id),unit_id=COALESCE(NULLIF(excluded.unit_id,''),token_usage.unit_id),
		role=COALESCE(NULLIF(excluded.role,''),token_usage.role),tier=COALESCE(NULLIF(excluded.tier,''),token_usage.tier),
		attempt_id=COALESCE(NULLIF(excluded.attempt_id,''),token_usage.attempt_id),
		provider=COALESCE(NULLIF(excluded.provider,''),token_usage.provider),harness=excluded.harness,
		model=COALESCE(NULLIF(excluded.model,''),token_usage.model),
		input_tokens=excluded.input_tokens,output_tokens=excluded.output_tokens,cache_read_tokens=excluded.cache_read_tokens,
		cache_write_tokens=excluded.cache_write_tokens,occurred_at=excluded.occurred_at`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, r := range records {
		if r.SessionID == "" || r.SourceRef == "" || r.Harness == "" || r.OccurredAt.IsZero() ||
			r.Input < 0 || r.Output < 0 || r.CacheRead < 0 || r.CacheWrite < 0 {
			return fmt.Errorf("invalid usage observation for session %q response %q", r.SessionID, r.SourceRef)
		}
		_, err = stmt.ExecContext(ctx, r.SessionID, r.SourceRef, r.RunID, r.UnitID, r.Role, r.Harness, r.Provider, r.Model, r.Tier, r.AttemptID, r.Input, r.Output, r.CacheRead, r.CacheWrite, r.OccurredAt.UTC().Format(time.RFC3339Nano))
		if err != nil {
			return err
		}
	}
	return tx.Commit()
}

// RecordAttempts retains claimed iterations even when their transcripts have
// no usage events. Replays fill attribution and closure without erasing them.
func (s *Store) RecordAttempts(ctx context.Context, attempts []UsageAttempt) error {
	if len(attempts) == 0 {
		return nil
	}
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stmt, err := tx.PrepareContext(ctx, `INSERT INTO usage_attempts
		(id,session_id,run_id,unit_id,role,tier,claimed_at,closed_at) VALUES (?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET
		run_id=COALESCE(NULLIF(excluded.run_id,''),usage_attempts.run_id),
		unit_id=COALESCE(NULLIF(excluded.unit_id,''),usage_attempts.unit_id),
		role=COALESCE(NULLIF(excluded.role,''),usage_attempts.role),
		tier=COALESCE(NULLIF(excluded.tier,''),usage_attempts.tier),
		closed_at=COALESCE(excluded.closed_at,usage_attempts.closed_at)
		WHERE usage_attempts.session_id=excluded.session_id`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, a := range attempts {
		if a.ID == "" || a.SessionID == "" || a.ClaimedAt.IsZero() || (!a.ClosedAt.IsZero() && a.ClosedAt.Before(a.ClaimedAt)) {
			return fmt.Errorf("invalid usage attempt %q for session %q", a.ID, a.SessionID)
		}
		var closed any
		if !a.ClosedAt.IsZero() {
			closed = a.ClosedAt.UTC().Format(time.RFC3339Nano)
		}
		_, err = stmt.ExecContext(ctx, a.ID, a.SessionID, a.RunID, a.UnitID, a.Role, a.Tier,
			a.ClaimedAt.UTC().Format(time.RFC3339Nano), closed)
		if err != nil {
			return err
		}
	}
	return tx.Commit()
}

// RunTokens includes cached tokens. A nil result means nothing was observed.
func (s *Store) RunTokens(ctx context.Context, run string) (*int64, error) {
	var value *int64
	err := s.DB.QueryRowContext(ctx, `SELECT sum(input_tokens + output_tokens + cache_read_tokens + cache_write_tokens)
		FROM token_usage WHERE run_id = ?`, run).Scan(&value)
	return value, err
}
