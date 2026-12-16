package livestate

import (
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// gateWaitGrace is how long past its own limit a wait still counts: the last
// try may be running. An older file is of a gate that was killed.
const gateWaitGrace = 2 * time.Minute

// gateOutages reads what the running gates wait for, by run. A gate keeps it
// in a file, not in the store (lib/gate-retry.rb): the store may be what is
// down. Of a run's gates the one that waits longest counts. A file that cannot
// be read is left out: it only explains a state other facts establish.
func (c *Client) gateOutages(now time.Time) map[string]apigen.GateOutage {
	if c.CityDir == "" {
		return nil
	}
	dir := filepath.Join(c.CityDir, ".gc", "bulletfarm", "gate-waits")
	files, err := os.ReadDir(dir)
	if err != nil {
		return nil
	}
	outages := map[string]apigen.GateOutage{}
	for _, file := range files {
		if !file.Type().IsRegular() || filepath.Ext(file.Name()) != ".json" {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(dir, file.Name()))
		if errors.Is(err, fs.ErrNotExist) || err != nil || len(raw) > 64*1024 {
			continue
		}
		var wait struct {
			Run, Step, Unit string
			Waiting         *struct {
				For, Reason, Since, Until string
			}
		}
		if json.Unmarshal(raw, &wait) != nil || wait.Run == "" || wait.Waiting == nil {
			continue
		}
		w := wait.Waiting
		until, err := time.Parse(time.RFC3339, w.Until)
		outage := apigen.GateOutage{OutageOf: apigen.GateOutageOutageOf(w.For), Gate: gateName(&apigen.RunGate{Step: wait.Step, Unit: wait.Unit}),
			Reason: w.Reason, Since: w.Since, RetriesUntil: w.Until}
		if err != nil || now.After(until.Add(gateWaitGrace)) || !outage.OutageOf.Valid() {
			continue
		}
		if known, ok := outages[wait.Run]; !ok || outage.Since < known.Since {
			outages[wait.Run] = outage
		}
	}
	return outages
}

// applyGateOutages names the forge or the bead store as what a run waits for
// while its gate repeats a failed call. The gate goes on by itself, so the run
// stays active; a step an agent session holds, or a stop, says more.
func (c *Client) applyGateOutages(runs []apigen.Run) {
	var outages map[string]apigen.GateOutage
	for i := range runs {
		next := &runs[i].NextAction
		if runs[i].Status == "closed" || runs[i].Kind == "legacy" || next.State != "active" || next.Holder != "" {
			continue
		}
		if outages == nil {
			if outages = c.gateOutages(time.Now()); len(outages) == 0 {
				return
			}
		}
		outage, ok := outages[runs[i].Id]
		if !ok {
			continue
		}
		what := "The forge"
		if outage.OutageOf == apigen.Store {
			what = "The bead store"
		}
		next.Outage = &outage
		until, _ := time.Parse(time.RFC3339, outage.RetriesUntil)
		next.WaitingFor = fmt.Sprintf("%s: the %s tries again until %s UTC. %s", what, outage.Gate, until.UTC().Format("15:04"), outage.Reason)
		next.AdvanceBy = what
	}
}
