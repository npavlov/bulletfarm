package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// agentAction shares the API's session lookup and scoped suspension with the pack CLI.
func agentAction(args []string, stdout, stderr io.Writer) int {
	f := flag.NewFlagSet("agents", flag.ContinueOnError)
	f.SetOutput(stderr)
	city := f.String("city", "", "city directory")
	rig := f.String("rig", "", "rig name")
	if err := f.Parse(args); err != nil || *city == "" || *rig == "" {
		return 2
	}
	client := livestate.Client{Runner: gcexec.Exec{Binary: os.Getenv("GC_BIN"), CityDir: *city}, Rig: *rig}
	var value any
	var err error
	ctx := context.Background()
	switch {
	case f.Arg(0) == "list" && (f.NArg() == 1 || f.NArg() == 2):
		var agents []apigen.AgentSession
		agents, err = client.ListAgents(ctx, apigen.ListAgentsParamsState(f.Arg(1)))
		value = apigen.AgentSessionList{Agents: agents}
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
