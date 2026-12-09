package budget

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// Finish retains an already completed subject when a limit is exhausted. The
// control bead still awaits this subject, so gc neither validates nor retries
// the step until the operator raises the limit or aborts the run.
func Finish(ctx context.Context, runner gcexec.Runner, usage Usage, cfg config.Config, rig, run, bead, track string) (string, error) {
	args := []string{"--rig", rig, "bd"}
	var subject *heldStep
	if track == "witness" {
		step, err := readSubject(ctx, runner, args, bead)
		if err != nil {
			return "", err
		}
		subject = &step
		// A Code Review run is its review bead, the ID its usage is recorded
		// under; the step's bf.run_id names the convoy of its workflow.
		if review := step.field("bf.review_id"); review != "" {
			run = review
		}
	}
	reason, err := holdReason(ctx, usage, cfg, run, track)
	if err != nil {
		return "", err
	}
	if reason == "" {
		_, err = runner.Run(ctx, append(args, "close", bead)...)
		return reason, err
	}
	if subject == nil {
		step, err := readSubject(ctx, runner, args, bead)
		if err != nil {
			return "", err
		}
		subject = &step
	}
	if subject.Status == "closed" {
		return "", nil
	}
	_, err = runner.Run(ctx, append(args, "update", bead, "--if-status", subject.Status, "--status", "deferred", "--set-metadata", "bf.budget_hold=true", "--set-metadata", "bf.budget_run="+run, "--set-metadata", "bf.budget_track="+track, "--set-metadata", "bf.budget_reason="+reason)...)
	return reason, err
}

func readSubject(ctx context.Context, runner gcexec.Runner, args []string, bead string) (heldStep, error) {
	out, err := runner.Run(ctx, append(args, "show", bead, "--json")...)
	if err != nil {
		return heldStep{}, err
	}
	var rows []heldStep
	if err := json.Unmarshal(out, &rows); err != nil {
		return heldStep{}, err
	}
	if len(rows) != 1 || rows[0].ID != bead {
		return heldStep{}, fmt.Errorf("missing budget subject %s", bead)
	}
	return rows[0], nil
}

func holdReason(ctx context.Context, usage Usage, cfg config.Config, run, track string) (string, error) {
	meters, err := Meters(ctx, usage, cfg, run)
	if err != nil {
		return "", err
	}
	var reasons []string
	for _, m := range meters {
		if m.Limit == 0 || (m.Scope == "witness" && track != "witness") {
			continue
		}
		if m.Status == "exhausted" {
			reasons = append(reasons, fmt.Sprintf("%s %d/%d", m.Scope, m.Used, m.Limit))
		}
	}
	return strings.Join(reasons, ", "), nil
}

type heldStep struct {
	ID       string
	Status   string
	Metadata map[string]json.RawMessage
}

func (s heldStep) field(key string) string {
	var value string
	if json.Unmarshal(s.Metadata[key], &value) == nil {
		return value
	}
	return string(s.Metadata[key])
}

// Reconcile closes only a deferred subject stamped by Finish. An aborted
// workflow may already have closed it. No path reopens a closed bead.
func Reconcile(ctx context.Context, runner gcexec.Runner, usage Usage, cfg config.Config, rig string) error {
	args := []string{"--rig", rig, "bd"}
	out, err := runner.Run(ctx, append(args, "list", "--status", "deferred", "--include-ephemeral", "--limit", "0", "--metadata-field", "bf.budget_hold=true", "--json")...)
	if err != nil {
		return err
	}
	var steps []heldStep
	if err := json.Unmarshal(out, &steps); err != nil {
		return err
	}
	var failures []error
	for _, step := range steps {
		run, track := step.field("bf.budget_run"), step.field("bf.budget_track")
		if step.Status != "deferred" || step.field("bf.budget_hold") != "true" || run == "" || (track != "pipeline" && track != "witness") {
			continue
		}
		reason, err := holdReason(ctx, usage, cfg, run, track)
		if err == nil && reason == "" {
			_, err = runner.Run(ctx, append(args, "close", step.ID, "--reason", "Token budget allows the completed step to reach its gate")...)
		}
		if err != nil {
			failures = append(failures, fmt.Errorf("budget hold %s: %w", step.ID, err))
		}
	}
	return errors.Join(failures...)
}
