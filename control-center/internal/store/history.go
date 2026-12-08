package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"strconv"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

type historyBead struct {
	ID           string                     `json:"id"`
	Type         string                     `json:"issue_type"`
	Status       string                     `json:"status"`
	Title        string                     `json:"title"`
	Created      string                     `json:"created_at"`
	Started      string                     `json:"started_at"`
	Closed       string                     `json:"closed_at"`
	Fields       map[string]json.RawMessage `json:"metadata"`
	Dependencies []struct {
		Type string `json:"type"`
		ID   string `json:"depends_on_id"`
	} `json:"dependencies"`
}

func (b historyBead) field(names ...string) string {
	for _, n := range names {
		v := b.Fields[n]
		if len(v) == 0 || string(v) == "null" {
			continue
		}
		var value string
		if json.Unmarshal(v, &value) != nil {
			value = string(v)
		}
		if value != "" {
			return value
		}
	}
	return ""
}

func (b historyBead) start() string {
	if b.Started != "" {
		return b.Started
	}
	return b.Created
}

func historyBeads(ctx context.Context, runner gcexec.Runner, rig string, filters ...string) ([]historyBead, error) {
	args := []string{}
	if rig != "" {
		args = append(args, "--rig", rig)
	}
	args = append(args, "bd", "list", "--json", "--limit", "0")
	out, err := runner.Run(ctx, append(args, filters...)...)
	if err != nil {
		return nil, err
	}
	var beads []historyBead
	if err = json.Unmarshal(out, &beads); err != nil {
		return nil, fmt.Errorf("decode bead history: %w", err)
	}
	return beads, nil
}

// ImportHistory can run against an empty or populated database. Read engine
// snapshots before opening the write transaction so gc failures leave it intact.
func (s *Store) ImportHistory(ctx context.Context, runner gcexec.Runner, rig string) error {
	convoys, err := historyBeads(ctx, runner, rig, "--type", "convoy", "--all")
	if err != nil {
		return err
	}
	closed, err := historyBeads(ctx, runner, rig, "--status", "closed")
	if err != nil {
		return err
	}
	byID := make(map[string]historyBead, len(closed))
	final := map[string]historyBead{}
	reviewRoots := map[string]historyBead{}
	for _, b := range closed {
		if b.Status != "closed" {
			continue
		}
		byID[b.ID] = b
		if b.field("gc.kind") == "workflow" && b.field("gc.outcome") != "" {
			if review := b.field("gc.var.review_bead"); review != "" {
				reviewRoots[review] = b
			}
			id := b.field("gc.input_convoy_id")
			prev, found := final[id]
			if !found || laterClosure(b, prev) {
				final[id] = b
			}
		}
	}
	// A watch can be disabled or removed while a review runs. Its next
	// sweep may never close the intake, even though the workflow finished.
	reviews := make(map[string]historyBead)
	for id, b := range byID {
		if b.field("bf.order_name") != "" && (b.field("bf.verdict") != "" || b.field("bf.review_outcome") != "") {
			reviews[id] = b
		}
	}
	for id := range reviewRoots {
		if _, found := reviews[id]; found {
			continue
		}
		intakes, err := historyBeads(ctx, runner, rig, "--has-metadata-key", "bf.review_watch", "--all")
		if err != nil {
			return err
		}
		for _, b := range intakes {
			if _, done := reviewRoots[b.ID]; done && b.field("bf.order_name") != "" {
				reviews[b.ID] = b
			}
		}
		break
	}
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for id, b := range reviews {
		root := reviewRoots[id]
		if root.ID == "" {
			root = byID[b.field("bf.workflow_id")]
		}
		if root.Closed != "" {
			b.Closed = root.Closed
		}
		outcome := root.field("gc.outcome")
		if outcome == "" {
			outcome = b.field("bf.review_outcome")
		}
		verdict := b.field("bf.verdict")
		if outcome != "" && (outcome != "pass" || verdict == "") {
			verdict = outcome
			if verdict == "canceled" {
				verdict = "cancel"
			}
		}
		if err := recordReview(ctx, tx, b, root.field("gc.input_convoy_id"), verdict); err != nil {
			return fmt.Errorf("review %s: %w", b.ID, err)
		}
	}
	for _, c := range convoys {
		if c.Type != "convoy" || c.field("gc.synthetic") == "true" || c.field("bf.spec_path", "bf.spec_dir", "bf.run_id", "bf.qa_source") == "" {
			continue
		}
		// A specialist crew's convoy names the run it works for: it is one of
		// that run's workflows, whose usage is the run's, not a run of its own.
		// Forget one an earlier import recorded as a run.
		if parent := c.field("bf.run_id"); parent != "" && parent != c.ID {
			if _, err := tx.ExecContext(ctx, `DELETE FROM units WHERE run_id=?`, c.ID); err != nil {
				return fmt.Errorf("crew %s: %w", c.ID, err)
			}
			if _, err := tx.ExecContext(ctx, `DELETE FROM runs WHERE id=?`, c.ID); err != nil {
				return fmt.Errorf("crew %s: %w", c.ID, err)
			}
			continue
		}
		root, finalized := final[c.ID]
		if !finalized && c.Status != "closed" {
			continue
		}
		outcome := root.field("gc.outcome")
		finished := root.Closed
		if !finalized {
			outcome = c.field("gc.outcome", "bf.outcome")
			finished = c.Closed
		}
		formula := root.field("gc.formula_name")
		if formula == "" && c.field("bf.qa_source") != "" {
			formula = "bulletfarm-qa"
		}
		_, err = tx.ExecContext(ctx, `INSERT INTO runs(id,rig,title,formula,mode,outcome,started_at,finished_at)
			VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET rig=excluded.rig,title=excluded.title,
			formula=excluded.formula,mode=excluded.mode,outcome=excluded.outcome,started_at=excluded.started_at,finished_at=excluded.finished_at`,
			c.ID, rig, c.Title, formula, c.field("bf.mode"), outcome, c.start(), finished)
		if err != nil {
			return fmt.Errorf("run %s: %w", c.ID, err)
		}
		for _, dep := range c.Dependencies {
			b, ok := byID[dep.ID]
			if dep.Type != "tracks" || !ok {
				continue
			}
			n, err := b.number("bf.unit_attempts", "gc.attempt")
			if err != nil {
				return err
			}
			_, err = tx.ExecContext(ctx, `INSERT INTO units(id,run_id,step_ref,role,tier,attempts,outcome,started_at,finished_at)
				VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET run_id=excluded.run_id,step_ref=excluded.step_ref,
				role=excluded.role,tier=excluded.tier,attempts=excluded.attempts,outcome=excluded.outcome,
				started_at=excluded.started_at,finished_at=excluded.finished_at`,
				b.ID, c.ID, b.field("bf.unit_id", "gc.step_ref"), b.field("bf.role"), b.field("bf.tier"), n, b.field("gc.outcome", "bf.outcome"), b.start(), b.Closed)
			if err != nil {
				return fmt.Errorf("unit %s: %w", b.ID, err)
			}
		}
	}
	return tx.Commit()
}

func laterClosure(a, b historyBead) bool {
	t1, _ := time.Parse(time.RFC3339Nano, a.Closed)
	t2, _ := time.Parse(time.RFC3339Nano, b.Closed)
	return t1.After(t2) || (t1.Equal(t2) && a.ID > b.ID)
}

func (b historyBead) number(names ...string) (int, error) {
	raw := b.field(names...)
	if raw == "" {
		return 0, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("bead %s: invalid %s", b.ID, names[0])
	}
	return n, nil
}

func recordReview(ctx context.Context, tx *sql.Tx, b historyBead, convoyID, verdict string) error {
	number, err := b.number("bf.change_number")
	if err != nil {
		return err
	}
	count, err := b.number("bf.findings_count")
	if err != nil {
		return err
	}
	posted := false
	if raw := b.field("bf.posted"); raw != "" {
		posted, err = strconv.ParseBool(raw)
		if err != nil {
			return err
		}
	}
	lanes := b.field("bf.review_lanes")
	if lanes == "" {
		lanes = "[]"
	}
	var names []string
	if err := json.Unmarshal([]byte(lanes), &names); err != nil || names == nil {
		return fmt.Errorf("invalid bf.review_lanes")
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO reviews(id,order_name,forge,host,repository,change_number,head_sha,verdict,findings_count,posted,reviewed_at,lanes,convoy_id)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET order_name=excluded.order_name,forge=excluded.forge,host=excluded.host,
		repository=excluded.repository,change_number=excluded.change_number,head_sha=excluded.head_sha,verdict=excluded.verdict,
		findings_count=excluded.findings_count,posted=excluded.posted,reviewed_at=excluded.reviewed_at,lanes=excluded.lanes,
		convoy_id=coalesce(nullif(excluded.convoy_id,''),reviews.convoy_id)`,
		b.ID, b.field("bf.order_name"), b.field("bf.forge"), b.field("bf.host"), b.field("bf.repository"), number, b.field("bf.head_sha"),
		verdict, count, posted, b.Closed, lanes, convoyID)
	return err
}
