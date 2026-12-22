package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// UsageRecord is one model response in a harness session. SourceRef is the
// stable response ID. Counters describe this response, not session totals.
// Effort is the reasoning effort the harness recorded for the response,
// empty when it recorded none.
type UsageRecord struct {
	SessionID, SourceRef                                string
	RunID, UnitID, Role, Harness, Provider, Model, Tier string
	Effort, AttemptID                                   string
	Input, Output, CacheRead, CacheWrite                int64
	// CacheWrite1h is the part of CacheWrite kept for an hour, which costs more
	// than the usual five minutes; nil when the harness did not record it.
	CacheWrite1h *int64
	OccurredAt   time.Time
}

// UsageAttempt is one claimed iteration in a harness session. Its timestamps
// are the observable bounds used for handoff and execution duration reports.
type UsageAttempt struct {
	ID, SessionID, RunID, UnitID, Role, Tier string
	// Formula is gc.formula_name of the workflow the claimed step belongs to.
	Formula   string
	ClaimedAt time.Time
	ClosedAt  time.Time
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
		(session_id,source_ref,run_id,unit_id,role,harness,provider,model,effort,tier,attempt_id,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cache_write_1h_tokens,occurred_at)
		VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(session_id,source_ref) DO UPDATE SET
		run_id=COALESCE(NULLIF(excluded.run_id,''),token_usage.run_id),unit_id=COALESCE(NULLIF(excluded.unit_id,''),token_usage.unit_id),
		role=COALESCE(NULLIF(excluded.role,''),token_usage.role),tier=COALESCE(NULLIF(excluded.tier,''),token_usage.tier),
		attempt_id=COALESCE(NULLIF(excluded.attempt_id,''),token_usage.attempt_id),
		overhead=CASE WHEN excluded.attempt_id<>'' THEN 0 ELSE token_usage.overhead END,
		provider=COALESCE(NULLIF(excluded.provider,''),token_usage.provider),harness=excluded.harness,
		model=COALESCE(NULLIF(excluded.model,''),token_usage.model),effort=COALESCE(NULLIF(excluded.effort,''),token_usage.effort),
		input_tokens=excluded.input_tokens,output_tokens=excluded.output_tokens,cache_read_tokens=excluded.cache_read_tokens,
		cache_write_tokens=excluded.cache_write_tokens,
		cache_write_1h_tokens=COALESCE(excluded.cache_write_1h_tokens,token_usage.cache_write_1h_tokens),occurred_at=excluded.occurred_at`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, r := range records {
		if r.SessionID == "" || r.SourceRef == "" || r.Harness == "" || r.OccurredAt.IsZero() ||
			r.Input < 0 || r.Output < 0 || r.CacheRead < 0 || r.CacheWrite < 0 ||
			r.CacheWrite1h != nil && (*r.CacheWrite1h < 0 || *r.CacheWrite1h > r.CacheWrite) {
			return fmt.Errorf("invalid usage observation for session %q response %q", r.SessionID, r.SourceRef)
		}
		_, err = stmt.ExecContext(ctx, r.SessionID, r.SourceRef, r.RunID, r.UnitID, r.Role, r.Harness, r.Provider, r.Model, r.Effort, r.Tier, r.AttemptID, r.Input, r.Output, r.CacheRead, r.CacheWrite, r.CacheWrite1h, r.OccurredAt.UTC().Format(time.RFC3339Nano))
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
		(id,session_id,run_id,unit_id,role,tier,formula,claimed_at,closed_at) VALUES (?,?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET
		run_id=COALESCE(NULLIF(excluded.run_id,''),usage_attempts.run_id),
		formula=CASE WHEN excluded.formula<>'' THEN excluded.formula ELSE COALESCE(usage_attempts.formula,'') END,
		unit_id=COALESCE(NULLIF(excluded.unit_id,''),usage_attempts.unit_id),
		role=COALESCE(NULLIF(excluded.role,''),usage_attempts.role),
		tier=COALESCE(NULLIF(excluded.tier,''),usage_attempts.tier),
		closed_at=COALESCE(excluded.closed_at,usage_attempts.closed_at)
		WHERE usage_attempts.session_id=excluded.session_id`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	// The claim is gc's record of the run an attempt worked for: responses
	// already assigned to the attempt follow it when that run is corrected.
	follow, err := tx.PrepareContext(ctx, `UPDATE token_usage SET run_id=?,unit_id=COALESCE(NULLIF(?,''),unit_id)
		WHERE attempt_id=? AND session_id=? AND (run_id<>? OR (?<>'' AND unit_id<>?))`)
	if err != nil {
		return err
	}
	defer follow.Close()
	for _, a := range attempts {
		if a.ID == "" || a.SessionID == "" || a.ClaimedAt.IsZero() || (!a.ClosedAt.IsZero() && a.ClosedAt.Before(a.ClaimedAt)) {
			return fmt.Errorf("invalid usage attempt %q for session %q", a.ID, a.SessionID)
		}
		var closed any
		if !a.ClosedAt.IsZero() {
			closed = a.ClosedAt.UTC().Format(time.RFC3339Nano)
		}
		_, err = stmt.ExecContext(ctx, a.ID, a.SessionID, a.RunID, a.UnitID, a.Role, a.Tier, a.Formula,
			a.ClaimedAt.UTC().Format(time.RFC3339Nano), closed)
		if err != nil {
			return err
		}
		if a.RunID != "" {
			if _, err = follow.ExecContext(ctx, a.RunID, a.UnitID, a.ID, a.SessionID, a.RunID, a.UnitID, a.UnitID); err != nil {
				return err
			}
		}
	}
	return tx.Commit()
}

// SessionsAwaitingClaims returns the sessions with an attempt recorded before
// formulas were, or marked to have its run read from its claim again (a Code
// Review step recorded under its workflow's convoy), so the importer can fill
// them from gc's claims even when the session's transcript need not be read
// again.
func (s *Store) SessionsAwaitingClaims(ctx context.Context) (map[string]bool, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT DISTINCT session_id FROM usage_attempts WHERE formula IS NULL OR reattribute<>0`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	missing := map[string]bool{}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		missing[id] = true
	}
	return missing, rows.Err()
}

// ClaimsResolved records that every claim gc still holds for a session has
// been read: its attempts still without a formula keep none, attempts whose
// claim is gone keep their run, and neither is looked up again.
func (s *Store) ClaimsResolved(ctx context.Context, sessionID string) error {
	_, err := s.DB.ExecContext(ctx, `UPDATE usage_attempts SET formula=coalesce(formula,''),reattribute=0
		WHERE session_id=? AND (formula IS NULL OR reattribute<>0)`, sessionID)
	return err
}

// AttributeSessionOverhead assigns a session's out-of-claim responses (the
// start before its claim, the closing turn after the claimed step closed) to
// the run, unit and tier of its claim, marked as session overhead, when the
// session claimed exactly one step in its life and that claim names a run.
// Only sessions imported after they ended with every claim read qualify
// (usage_transcripts.final), so a live session is decided once it ends and
// its claims are final. Responses of any other session stay unattributed.
// It returns the number of responses moved out of the unattributed bucket.
func (s *Store) AttributeSessionOverhead(ctx context.Context) (int64, error) {
	res, err := s.DB.ExecContext(ctx, `WITH single AS (
			SELECT session_id, min(id) id, min(run_id) run_id, min(unit_id) unit_id, min(tier) tier
			FROM usage_attempts GROUP BY session_id HAVING count(*)=1
		)
		UPDATE token_usage SET run_id=single.run_id, unit_id=single.unit_id, attempt_id=single.id, overhead=1,
			tier=CASE WHEN token_usage.tier<>'' THEN token_usage.tier WHEN single.tier<>'' THEN single.tier
				ELSE coalesce((SELECT c.tier FROM token_usage c WHERE c.attempt_id=single.id AND c.overhead=0 AND c.tier<>'' LIMIT 1),'') END
		FROM single
		WHERE token_usage.session_id=single.session_id AND token_usage.run_id='' AND token_usage.attempt_id=''
			AND single.run_id<>''
			AND token_usage.session_id IN (SELECT session_id FROM usage_transcripts WHERE final<>0)`)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// TranscriptImport is the file state of a session's transcript when it was
// last imported. Final marks an import made after the session had closed with
// complete claim data; an unchanged final transcript need not be read again.
// Path is empty for an ended session that claimed nothing and left no file.
type TranscriptImport struct {
	SessionID, Path string
	Size            int64
	ModifiedAt      time.Time
	Final           bool
}

// TranscriptImported returns the last recorded import of a session's
// transcript, if any.
func (s *Store) TranscriptImported(ctx context.Context, sessionID string) (TranscriptImport, bool, error) {
	t := TranscriptImport{SessionID: sessionID}
	var modified string
	err := s.DB.QueryRowContext(ctx, `SELECT path,size,modified_at,final FROM usage_transcripts WHERE session_id=?`, sessionID).
		Scan(&t.Path, &t.Size, &modified, &t.Final)
	if errors.Is(err, sql.ErrNoRows) {
		return TranscriptImport{}, false, nil
	}
	if err != nil {
		return TranscriptImport{}, false, err
	}
	t.ModifiedAt, err = time.Parse(time.RFC3339Nano, modified)
	return t, err == nil, err
}

// RecordTranscriptImport remembers the transcript file state just imported.
func (s *Store) RecordTranscriptImport(ctx context.Context, t TranscriptImport) error {
	if t.SessionID == "" || t.Size < 0 || (t.Path == "" && !t.Final) {
		return fmt.Errorf("invalid transcript import for session %q", t.SessionID)
	}
	_, err := s.DB.ExecContext(ctx, `INSERT INTO usage_transcripts(session_id,path,size,modified_at,final,imported_at)
		VALUES (?,?,?,?,?,?) ON CONFLICT(session_id) DO UPDATE SET
		path=excluded.path,size=excluded.size,modified_at=excluded.modified_at,final=excluded.final,imported_at=excluded.imported_at`,
		t.SessionID, t.Path, t.Size, t.ModifiedAt.UTC().Format(time.RFC3339Nano), t.Final, time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

// SessionSettings is the model and reasoning effort a session's responses
// were recorded with. Either is empty when no recorded response names it.
type SessionSettings struct{ Model, Effort string }

// RecordedSessionSettings returns, for each of the given gc sessions with a
// recorded response, the model of its latest response naming one and the
// effort of its latest response naming one: what the session runs with now,
// as its transcript recorded it.
func (s *Store) RecordedSessionSettings(ctx context.Context, sessions []string) (map[string]SessionSettings, error) {
	found := map[string]SessionSettings{}
	if len(sessions) == 0 {
		return found, nil
	}
	ids, err := json.Marshal(sessions)
	if err != nil {
		return nil, err
	}
	rows, err := s.DB.QueryContext(ctx, `WITH ids(id) AS (SELECT DISTINCT value FROM json_each(?))
		SELECT id,
			coalesce((SELECT model FROM token_usage WHERE session_id=ids.id AND model<>'' ORDER BY occurred_at DESC, id DESC LIMIT 1),''),
			coalesce((SELECT effort FROM token_usage WHERE session_id=ids.id AND effort<>'' ORDER BY occurred_at DESC, id DESC LIMIT 1),'')
		FROM ids`, string(ids))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var settings SessionSettings
		if err := rows.Scan(&id, &settings.Model, &settings.Effort); err != nil {
			return nil, err
		}
		if settings != (SessionSettings{}) {
			found[id] = settings
		}
	}
	return found, rows.Err()
}

// RunTokens is all of a run's recorded tokens and the part of them read from
// the prompt cache. A nil result means nothing was observed.
func (s *Store) RunTokens(ctx context.Context, run string) (total, cacheRead *int64, err error) {
	err = s.DB.QueryRowContext(ctx, `SELECT sum(input_tokens + output_tokens + cache_read_tokens + cache_write_tokens), sum(cache_read_tokens)
		FROM token_usage WHERE run_id = ?`, run).Scan(&total, &cacheRead)
	return total, cacheRead, err
}

// UsedModels are the models with recorded usage.
func (s *Store) UsedModels(ctx context.Context) ([]string, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT DISTINCT model FROM token_usage WHERE model<>'' ORDER BY model`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var models []string
	for rows.Next() {
		var model string
		if err := rows.Scan(&model); err != nil {
			return nil, err
		}
		models = append(models, model)
	}
	return models, rows.Err()
}

// RunAttempts returns the claimed steps recorded for a run, oldest first.
func (s *Store) RunAttempts(ctx context.Context, run string) ([]UsageAttempt, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id,session_id,run_id,unit_id,role,tier,coalesce(formula,''),claimed_at,coalesce(closed_at,'')
		FROM usage_attempts WHERE run_id=? ORDER BY claimed_at,id`, run)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var attempts []UsageAttempt
	for rows.Next() {
		var a UsageAttempt
		var claimed, closed string
		if err := rows.Scan(&a.ID, &a.SessionID, &a.RunID, &a.UnitID, &a.Role, &a.Tier, &a.Formula, &claimed, &closed); err != nil {
			return nil, err
		}
		if a.ClaimedAt, err = time.Parse(time.RFC3339Nano, claimed); err != nil {
			return nil, err
		}
		if closed != "" {
			if a.ClosedAt, err = time.Parse(time.RFC3339Nano, closed); err != nil {
				return nil, err
			}
		}
		attempts = append(attempts, a)
	}
	return attempts, rows.Err()
}
