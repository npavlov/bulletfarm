package livestate

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ErrCityUpgrade is upgrade-city refusing to move the city.
var ErrCityUpgrade = errors.New("city upgrade refused")

// cityUpgradeTimeout bounds the move: preflight of every rig, each of which
// can take tens of seconds.
const cityUpgradeTimeout = 10 * time.Minute

// InstalledCLI runs the verbs of the installed pack itself:
// `bulletfarm --city CITY VERB`, not `gc --city CITY bulletfarm VERB`, which
// is the verb of the pack the city names and does not exist once that pack is
// gone. The binary is the one installed beside this control center's, else
// the one on PATH (a version this service outlived may have been removed).
func InstalledCLI(cityDir, gcBinary string) gcexec.Runner {
	binary := "bulletfarm"
	if self, err := os.Executable(); err == nil {
		dir := filepath.Dir(self)
		// An installation keeps both in bin/; a checkout builds this one in
		// control-center/bin/.
		for _, candidate := range []string{filepath.Join(dir, binary), filepath.Join(dir, "..", "..", "bin", binary)} {
			if found, err := exec.LookPath(candidate); err == nil {
				binary = found
				break
			}
		}
	}
	runner := gcexec.Exec{Binary: binary, CityDir: cityDir}
	if gcBinary != "" {
		runner.Env = []string{"GC_BIN=" + gcBinary}
	}
	return runner
}

// cityVerb runs `bulletfarm upgrade-city` and decodes its document, which it
// also prints when it exits 1 because the answer is no: the city needs the
// move (--check), or preflight failed after it.
func (c *Client) cityVerb(ctx context.Context, dst any, args ...string) error {
	const op = "bulletfarm upgrade-city"
	if c.Installed == nil {
		return asUpstream(op, errors.New("the installed bulletfarm CLI is not available"))
	}
	installed := &Client{Runner: c.Installed}
	out, err := installed.run(ctx, op, append([]string{"upgrade-city"}, append(args, "--json")...)...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 1 {
		if len(bytes.TrimSpace(exit.Stdout)) == 0 {
			return refused(ErrCityUpgrade, "Could not move the city", op, exit)
		}
		out, err = exit.Stdout, nil
	}
	if err != nil {
		return err
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), dst); err != nil {
		return asUpstream(op, err)
	}
	return nil
}

// CityPack reads which pack the city names and the installed one.
func (c *Client) CityPack(ctx context.Context) (apigen.CityPack, error) {
	var pack apigen.CityPack
	if err := c.cityVerb(gcexec.WithTimeout(ctx, time.Minute), &pack, "--check"); err != nil {
		return pack, err
	}
	if !pack.PackState.Valid() || pack.ActiveRuns == nil {
		return pack, asUpstream("bulletfarm upgrade-city", errors.New("missing the pack's state or its active runs"))
	}
	return pack, nil
}

// UpgradeCity moves the city to the installed pack. It is not cancelled with
// the request: killed half-way it would leave the city's setup lock behind.
func (c *Client) UpgradeCity(ctx context.Context, force bool) (apigen.CityUpgrade, error) {
	var result struct {
		apigen.CityPack
		Changes []string                `json:"changes"`
		Next    []string                `json:"next"`
		Ready   *bool                   `json:"ready"`
		Checks  []apigen.ReadinessCheck `json:"checks"`
	}
	var args []string
	if force {
		args = append(args, "--force")
	}
	ctx = gcexec.WithTimeout(context.WithoutCancel(ctx), cityUpgradeTimeout)
	if err := c.cityVerb(ctx, &result, args...); err != nil {
		return apigen.CityUpgrade{}, err
	}
	if result.Ready == nil || result.Changes == nil || result.Next == nil || result.Checks == nil {
		return apigen.CityUpgrade{}, asUpstream("bulletfarm upgrade-city", errors.New("missing changes, next, ready or checks"))
	}
	return apigen.CityUpgrade{Pack: result.CityPack, Changes: result.Changes, Next: result.Next, Ready: *result.Ready, Checks: result.Checks}, nil
}
