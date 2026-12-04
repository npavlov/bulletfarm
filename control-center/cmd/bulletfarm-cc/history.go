package main

import (
	"context"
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
			if err := st.ImportHistory(ctx, source.Runner, source.Rig); err != nil && ctx.Err() == nil {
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
