package livestate

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// cityHaltTTL is how long one `gc status` answer is reused. gc status probes
// every agent session (about a second of CPU on a small city), and the event
// stream reads the runs every few seconds; a stopped city or suspended rig
// is an operator's act that a few seconds' delay does not misreport.
const cityHaltTTL = 15 * time.Second

// cityHaltCache holds the last `gc status` answer. It is the one cached
// read in this package: it says whether anything can advance, not what any
// run recorded.
type cityHaltCache struct {
	mu   sync.Mutex
	at   time.Time
	halt *apigen.CityHalt
}

// CityHalt reports why Gas City advances no work of the served rig now:
// the city's controller is stopped, the city is suspended, or the rig is
// suspended. It reads `gc status --json` (fixture: testdata/status_stopped.json),
// which exits 1 for a stopped city and still prints its result. nil while
// work can advance, and when the status cannot be read: a failed read says
// nothing about the city, and the views that need gc report it themselves.
func (c *Client) CityHalt(ctx context.Context) *apigen.CityHalt {
	c.halt.mu.Lock()
	defer c.halt.mu.Unlock()
	now := time.Now()
	if !c.halt.at.IsZero() && now.Sub(c.halt.at) < cityHaltTTL {
		return copyHalt(c.halt.halt)
	}
	halt, ok := c.readCityHalt(ctx)
	if ok {
		c.halt.at, c.halt.halt = now, halt
	}
	return copyHalt(halt)
}

func copyHalt(halt *apigen.CityHalt) *apigen.CityHalt {
	if halt == nil {
		return nil
	}
	out := *halt
	return &out
}

// readCityHalt reads gc status once. ok is false when it could not be read,
// so a cancelled request is not remembered as a running city.
func (c *Client) readCityHalt(ctx context.Context) (*apigen.CityHalt, bool) {
	out, err := c.run(ctx, "gc status", "status", "--json")
	if err != nil {
		var exit *gcexec.ExitError
		if !errors.As(err, &exit) || exit.ExitCode != 1 || len(bytes.TrimSpace(exit.Stdout)) == 0 {
			return nil, ctx.Err() == nil
		}
		out = exit.Stdout
	}
	var status struct {
		CityPath   string `json:"city_path"`
		Running    *bool  `json:"running"`
		Suspended  bool   `json:"suspended"`
		Controller struct {
			Running bool `json:"running"`
		} `json:"controller"`
		Rigs []struct {
			Name      string `json:"name"`
			Suspended bool   `json:"suspended"`
		} `json:"rigs"`
	}
	if json.Unmarshal(bytes.TrimSpace(out), &status) != nil || status.Running == nil {
		return nil, true
	}
	return cityHalt(c.Rig, status.CityPath, *status.Running || status.Controller.Running, status.Suspended,
		func(name string) bool {
			for _, rig := range status.Rigs {
				if rig.Name == name {
					return rig.Suspended
				}
			}
			return false
		}), true
}

// cityHalt words what gc status found. A stopped city comes first: resuming
// a suspended city or rig does nothing while its controller is down.
func cityHalt(rig, cityPath string, running, suspended bool, rigSuspended func(string) bool) *apigen.CityHalt {
	city := shellWord(cityPath)
	switch {
	case !running:
		resume := "gc start"
		if city != "" {
			resume += " " + city
		}
		return &apigen.CityHalt{HaltedBy: apigen.CityStopped, Resume: resume,
			Message: "The city is stopped: its controller is not running, so no agent works and no automation runs."}
	case suspended:
		resume := "gc resume"
		if city != "" {
			resume = "gc --city " + city + " resume"
		}
		return &apigen.CityHalt{HaltedBy: apigen.CitySuspended, Resume: resume,
			Message: "The city is suspended: no agent starts and no automation runs."}
	case rig != "" && rigSuspended(rig):
		resume := "gc rig resume " + shellWord(rig)
		if city != "" {
			resume = "gc --city " + city + " rig resume " + shellWord(rig)
		}
		return &apigen.CityHalt{HaltedBy: apigen.RigSuspended, Resume: resume,
			Message: "Rig " + rig + " is suspended: no agent starts on its work and its automations' runs do not advance."}
	}
	return nil
}

// shellWord quotes a path for a command a person copies, when it needs it.
func shellWord(word string) string {
	if word == "" || strings.Trim(word, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./~:@%+=-") == "" {
		return word
	}
	return "'" + strings.ReplaceAll(word, "'", `'\''`) + "'"
}

// applyCityHalt reports a halted city or rig on a run that waits for Gas City
// or an agent: nothing advances it until the operator resumes the city or
// rig. A run that waits for the operator, stopped, or finished keeps its
// next action; what the operator does there does not need the city running.
func applyCityHalt(next *apigen.RunNextAction, run apigen.Run, halt *apigen.CityHalt) {
	if halt == nil || run.Status == "closed" || run.Kind == "legacy" {
		return
	}
	if next.State != "active" && !(next.State == "waiting" && next.CurrentStep == unitDependencies) {
		return
	}
	stopped := *halt
	next.Halted = &stopped
	next.State = "waiting"
	next.WaitingFor = strings.TrimSuffix(halt.Message, ".") + "; nothing advances the run until it resumes"
	next.AdvanceBy = "Operator: run " + halt.Resume + "; then Gas City continues the step"
	next.Holder = ""
}

// applyListHalt reports a halted city or rig on the listed runs, reading gc
// status (or its cached answer) only when one of them could be held up.
func (c *Client) applyListHalt(ctx context.Context, runs []apigen.Run) {
	for i := range runs {
		probe := runs[i].NextAction
		applyCityHalt(&probe, runs[i], &apigen.CityHalt{})
		if probe.Halted == nil {
			continue
		}
		halt := c.CityHalt(ctx)
		if halt == nil {
			return
		}
		for j := i; j < len(runs); j++ {
			applyCityHalt(&runs[j].NextAction, runs[j], halt)
		}
		return
	}
}
