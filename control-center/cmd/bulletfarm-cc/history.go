package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/budget"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
	tokenusage "github.com/npavlov/bulletfarm/control-center/internal/usage"
)

// Run independently of live polling: an unavailable history source must not
// delay requests or prevent the control center from starting.
func startHistoryImport(ctx context.Context, st *store.Store, source *livestate.Client, cfg config.Config, changed <-chan struct{}, log *slog.Logger) func() {
	ctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		t := time.NewTicker(time.Minute)
		defer t.Stop()
		for {
			if err := importRigHistory(ctx, st, source); err != nil && ctx.Err() == nil {
				log.Warn("history import failed", "err", err)
			}
			if err := importRunTimings(ctx, st, source); err != nil && ctx.Err() == nil {
				log.Warn("run timing import failed", "err", err)
			}
			rig := source.Rig
			budgets := cfg.HasBudgets()
			if budgets {
				rig = ""
			} // Daily budgets cover every rig in the city.
			usageErr := tokenusage.Import(ctx, source.Runner, rig, st)
			if usageErr != nil && ctx.Err() == nil {
				log.Warn("Harness usage import failed", "err", usageErr)
			}
			if budgets {
				err := eachHistoryRig(ctx, &livestate.Client{Runner: source.Runner}, func(rig string) error {
					if rig == "" {
						return nil
					}
					return budget.Reconcile(ctx, source.Runner, st, cfg, rig)
				})
				if err != nil && ctx.Err() == nil {
					log.Warn("Budget hold reconciliation failed", "err", err)
				}
			}
			select {
			case <-ctx.Done():
				return
			case <-t.C:
			case <-changed:
			}
		}
	}()
	return func() { cancel(); <-done }
}

// An unscoped service reads both the HQ store and every registered rig's
// store. Each rig has an independent transaction, so one offline rig does
// not prevent other histories being refreshed.
func importRigHistory(ctx context.Context, st *store.Store, source *livestate.Client) error {
	return eachHistoryRig(ctx, source, func(rig string) error { return st.ImportHistory(ctx, source.Runner, rig) })
}

// importRunTimings works out where the time of newly finished runs went. A
// review does not name its rig, so a run counts as gone from the stores only
// after every rig was read.
func importRunTimings(ctx context.Context, st *store.Store, source *livestate.Client) error {
	gone := map[string]store.FinishedRun{}
	found := map[string]bool{}
	err := eachHistoryRig(ctx, source, func(rig string) error {
		runs, err := st.RunsAwaitingTiming(ctx, rig)
		if err != nil {
			return err
		}
		missing, err := tokenusage.ImportTimings(ctx, source.Runner, rig, source.CityDir, st, runs)
		if err != nil {
			return err
		}
		for _, run := range runs {
			found[run.ID] = found[run.ID] || !slices.Contains(missing, run)
		}
		for _, run := range missing {
			gone[run.ID] = run
		}
		return nil
	})
	if err != nil {
		return err
	}
	for id, run := range gone {
		if !found[id] {
			if err := st.RecordRunTiming(ctx, run, tokenusage.NoTiming(run)); err != nil {
				return err
			}
		}
	}
	return nil
}

func eachHistoryRig(ctx context.Context, source *livestate.Client, visit func(string) error) error {
	if source.Rig != "" {
		return visit(source.Rig)
	}
	out, err := source.Runner.Run(ctx, "rig", "list", "--json")
	if err != nil {
		return err
	}
	var result struct {
		OK   bool
		Rigs []struct {
			Name string
			HQ   bool
		}
	}
	if err := json.Unmarshal(out, &result); err != nil {
		return err
	}
	if !result.OK {
		return errors.New("gc rig list did not succeed")
	}
	var failures []error
	for _, rig := range result.Rigs {
		name := rig.Name
		if rig.HQ {
			name = ""
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := visit(name); err != nil {
			failures = append(failures, fmt.Errorf("rig %s: %w", rig.Name, err))
		}
	}
	return errors.Join(failures...)
}
