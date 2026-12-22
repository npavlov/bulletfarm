package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// inspect is the offline read path used by the status and show pack verbs.
func inspect(args []string, stdout, stderr io.Writer) int {
	f := flag.NewFlagSet("inspect", flag.ContinueOnError)
	f.SetOutput(stderr)
	city := f.String("city", "", "city directory")
	rig := f.String("rig", "", "rig name")
	progressOnly := f.Bool("progress-only", false, "read progress without the design document")
	featuresOnly := f.Bool("features-only", false, "list feature pipeline roots")
	includeCompleted := f.Bool("include-completed", false, "include finished features with features-only")
	finished := f.Bool("finished", false, "list finished runs of every type (the Harvest)")
	dbPath := f.String("db", "", "derived database")
	if err := f.Parse(args); err != nil || *city == "" || *rig == "" || f.NArg() > 1 || (*progressOnly && f.NArg() != 1) || (*featuresOnly && f.NArg() != 0) || (*includeCompleted && !*featuresOnly) || (*finished && (*featuresOnly || f.NArg() != 0)) {
		return 2
	}
	bin := os.Getenv("GC_BIN")
	if bin == "" {
		bin = "gc"
	}
	ctx := context.Background()
	client := livestate.Client{Runner: gcexec.Exec{Binary: bin, CityDir: *city}, CityDir: *city, Rig: *rig}
	if f.NArg() == 0 {
		var runs []apigen.Run
		var err error
		if *featuresOnly {
			runs, err = client.ListFeatures(ctx, *includeCompleted)
		} else if *finished {
			runs, err = client.ListFinishedRuns(ctx)
		} else {
			runs, err = client.ListRuns(ctx)
		}
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 1
		}
		if err := json.NewEncoder(stdout).Encode(apigen.RunList{Runs: runs}); err != nil {
			fmt.Fprintln(stderr, err)
			return 1
		}
		return 0
	}
	read := client.GetRun
	if *progressOnly {
		read = client.GetRunProgress
	}
	detail, err := read(ctx, f.Arg(0))
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if *dbPath == "" {
		*dbPath = filepath.Join(*city, store.DefaultRelPath)
	}
	if _, err := os.Stat(*dbPath); err == nil {
		path, err := filepath.Abs(*dbPath)
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 2
		}
		location := url.URL{Scheme: "file", Path: path, RawQuery: "mode=ro"}
		db, err := sql.Open("sqlite", location.String())
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 2
		}
		defer db.Close()
		detail.Tokens, detail.CacheReadTokens, err = (&store.Store{DB: db}).RunTokens(ctx, detail.Run.Id)
		if err != nil {
			fmt.Fprintln(stderr, err)
			return 2
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		fmt.Fprintln(stderr, err)
		return 2
	}
	if err := json.NewEncoder(stdout).Encode(detail); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}
