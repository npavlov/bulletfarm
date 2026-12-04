package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
	tokenusage "github.com/npavlov/bulletfarm/control-center/internal/usage"
)

// Run independently of live polling: an unavailable history source must not
// delay requests or prevent the control center from starting.
func startHistoryImport(ctx context.Context, st *store.Store, source *livestate.Client, log *slog.Logger) func() {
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
			if err := tokenusage.ImportClaude(ctx, source.Runner, source.Rig, st); err != nil && ctx.Err() == nil {
				log.Warn("Claude usage import failed", "err", err)
			}
			select {
			case <-ctx.Done():
				return
			case <-t.C:
			}
		}
	}()
	return func() { cancel(); <-done }
}

// An unscoped service reads both the HQ store and every registered rig's
// store. Each rig has an independent transaction, so one offline rig does
// not prevent other histories being refreshed.
func importRigHistory(ctx context.Context, st *store.Store, source *livestate.Client) error {
	if source.Rig != "" {
		return st.ImportHistory(ctx, source.Runner, source.Rig)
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
		if err := st.ImportHistory(ctx, source.Runner, name); err != nil {
			failures = append(failures, fmt.Errorf("rig %s: %w", rig.Name, err))
		}
	}
	return errors.Join(failures...)
}
