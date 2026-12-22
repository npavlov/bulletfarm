package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// Why a run has no timing in the report.
const (
	timingUnfinished = "Known once the run has finished."
	timingPending    = "Not worked out yet; the control center does it within a minute of the finish."
)

// FinishedRun is a run in the history: a convoy, or a Code Review's review
// bead, whose start the history does not record.
type FinishedRun struct {
	ID, StartedAt, FinishedAt string
}

// RunsAwaitingTiming lists the finished runs of a rig, and the finished
// reviews, whose time has not been worked out for their latest finish.
func (s *Store) RunsAwaitingTiming(ctx context.Context, rig string) ([]FinishedRun, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT f.id,f.started,f.finished FROM (
			SELECT id,coalesce(started_at,'') started,coalesce(finished_at,'') finished FROM runs WHERE rig=?
			UNION ALL SELECT id,'',coalesce(reviewed_at,'') FROM reviews
		) f LEFT JOIN run_timings t ON t.run_id=f.id
		WHERE f.finished<>'' AND (t.run_id IS NULL OR t.finished_at<>f.finished) ORDER BY f.id`, rig)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var runs []FinishedRun
	for rows.Next() {
		var run FinishedRun
		if err := rows.Scan(&run.ID, &run.StartedAt, &run.FinishedAt); err != nil {
			return nil, err
		}
		runs = append(runs, run)
	}
	return runs, rows.Err()
}

func (s *Store) RecordRunTiming(ctx context.Context, run FinishedRun, timing apigen.RunTiming) error {
	raw, err := json.Marshal(timing)
	if err != nil {
		return err
	}
	_, err = s.DB.ExecContext(ctx, `INSERT INTO run_timings(run_id,finished_at,timing) VALUES(?,?,?)
		ON CONFLICT(run_id) DO UPDATE SET finished_at=excluded.finished_at,timing=excluded.timing`, run.ID, run.FinishedAt, string(raw))
	return err
}

// runTiming reads the timing of a run for the finish the report shows.
func (s *Store) runTiming(ctx context.Context, run, finished string) (*apigen.RunTiming, string, error) {
	if finished == "" {
		return nil, timingUnfinished, nil
	}
	var raw string
	err := s.DB.QueryRowContext(ctx, `SELECT timing FROM run_timings WHERE run_id=? AND finished_at=?`, run, finished).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, timingPending, nil
	}
	if err != nil {
		return nil, "", err
	}
	var timing apigen.RunTiming
	if err := json.Unmarshal([]byte(raw), &timing); err != nil {
		return nil, "", err
	}
	return &timing, "", nil
}
