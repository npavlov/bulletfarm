package main

import (
	"context"
	"fmt"
	"io"
	"os"
	"regexp"

	"github.com/npavlov/bulletfarm/control-center/internal/budget"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
	tokenusage "github.com/npavlov/bulletfarm/control-center/internal/usage"
)

var stepIdentifier = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,255}$`)

// The trusted receipt completion path refreshes local usage at the boundary,
// including concurrent work that contributes to city-wide daily limits.
func finishBudgetStep(args []string, stderr io.Writer) int {
	if len(args) != 5 {
		return 2
	}
	city, rig, run, bead, track := args[0], args[1], args[2], args[3], args[4]
	if city == "" || !stepIdentifier.MatchString(rig) || !stepIdentifier.MatchString(run) || !stepIdentifier.MatchString(bead) || (track != "pipeline" && track != "witness") {
		return 2
	}
	cfg := config.Config{CityDir: city, DBPath: os.Getenv("BULLETFARM_CC_DB")}
	db, err := cfg.BudgetDatabase()
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 75
	}
	ctx := context.Background()
	st, err := store.Open(ctx, db)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 75
	}
	defer st.Close()
	bin := os.Getenv("GC_BIN")
	if bin == "" {
		bin = "gc"
	}
	runner := gcexec.Exec{Binary: bin, CityDir: city}
	if err := tokenusage.ImportClaude(ctx, runner, "", st); err != nil {
		fmt.Fprintln(stderr, "Usage refresh:", err)
	}
	reason, err := budget.Finish(ctx, runner, st, cfg, rig, run, bead, track)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 75
	}
	if reason != "" {
		fmt.Fprintf(stderr, "Budget hold on %s for %s: %s. Raise the limit or abort the run.\n", bead, run, reason)
	}
	return 0
}
