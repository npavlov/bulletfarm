package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// agentAction shares the API's session lookup and scoped suspension with the pack CLI.
func agentAction(args []string, stdout, stderr io.Writer) int {
	f := flag.NewFlagSet("agents", flag.ContinueOnError)
	f.SetOutput(stderr)
	city := f.String("city", "", "city directory")
	rig := f.String("rig", "", "rig name")
	dbPath := f.String("db", os.Getenv("BULLETFARM_CC_DB"), "control center database; default: <city>/"+store.DefaultRelPath)
	if err := f.Parse(args); err != nil || *city == "" || *rig == "" {
		return 2
	}
	client := livestate.Client{Runner: gcexec.Exec{Binary: os.Getenv("GC_BIN"), CityDir: *city}, Rig: *rig}
	var value any
	var err error
	ctx := context.Background()
	if *dbPath == "" {
		*dbPath = filepath.Join(*city, store.DefaultRelPath)
	}
	// The model and effort a session's responses were recorded with come from
	// the usage import. Without a current database (none yet, or one the
	// control center has not upgraded), sessions show their launch values.
	if st, openErr := store.OpenReadOnly(ctx, *dbPath); openErr == nil {
		defer st.Close()
		client.Settings, client.Attempts = st, st
	}
	switch {
	case f.Arg(0) == "list" && (f.NArg() == 1 || f.NArg() == 2):
		var agents []apigen.AgentSession
		agents, err = client.ListAgents(ctx, apigen.ListAgentsParamsState(f.Arg(1)))
		value = apigen.AgentSessionList{Agents: agents}
	case f.Arg(0) == "run" && f.NArg() == 2:
		value, err = client.RunAgents(ctx, f.Arg(1))
	case f.Arg(0) == "terminal-target" && f.NArg() == 2:
		value, err = client.AgentTerminalTarget(ctx, f.Arg(1))
	case f.Arg(0) == "show" && f.NArg() == 2:
		value, err = client.GetAgent(ctx, f.Arg(1))
	case f.Arg(0) == "stop" && f.NArg() == 2:
		value, err = client.StopAgent(ctx, f.Arg(1))
	default:
		return 2
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if err := json.NewEncoder(stdout).Encode(value); err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	return 0
}
