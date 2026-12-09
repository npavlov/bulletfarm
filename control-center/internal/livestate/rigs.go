package livestate

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ErrRigSetup marks a rig add or remove that was refused, by this package's
// checks or by the pack's rig verb.
var ErrRigSetup = errors.New("rig setup refused")

// rigSetupTimeout bounds `bulletfarm rig add`: it checks the forge, runs
// `gc rig add` (bd init), the setup preflight and the profile discovery.
const rigSetupTimeout = 15 * time.Minute

var rigName = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]*$`)

// RigListing is `gc bulletfarm rig list --json`: the city and its project
// rigs. The city's HQ store is left out; it is not a repository.
type RigListing struct {
	CityName string
	CityPath string
	Rigs     []apigen.Rig
}

// ListRigs reads the rigs bound to the city through the pack's rig verb,
// which passes `gc rig list --json` through unchanged ({"city_name",
// "city_path", "rigs": [{"name", "path", "prefix", "default_branch", "hq",
// "suspended"}]}; verified against gc 1.5.1). Served marks c.Rig.
func (c *Client) ListRigs(ctx context.Context) (RigListing, error) {
	const op = "gc bulletfarm rig list"
	var result struct {
		CityName string `json:"city_name"`
		CityPath string `json:"city_path"`
		Rigs     *[]struct {
			Name          string `json:"name"`
			Path          string `json:"path"`
			Prefix        string `json:"prefix"`
			DefaultBranch string `json:"default_branch"`
			HQ            bool   `json:"hq"`
			Suspended     bool   `json:"suspended"`
		} `json:"rigs"`
	}
	if err := c.runJSON(ctx, op, &result, "bulletfarm", "rig", "list", "--json"); err != nil {
		return RigListing{}, err
	}
	if result.Rigs == nil {
		return RigListing{}, asUpstream(op, errors.New("missing rigs array"))
	}
	listing := RigListing{CityName: result.CityName, CityPath: result.CityPath, Rigs: []apigen.Rig{}}
	for _, rig := range *result.Rigs {
		if rig.HQ || rig.Name == "" {
			continue
		}
		listing.Rigs = append(listing.Rigs, apigen.Rig{
			Name: rig.Name, Path: rig.Path, Prefix: rig.Prefix, DefaultBranch: rig.DefaultBranch,
			Suspended: rig.Suspended, Served: c.Rig != "" && rig.Name == c.Rig,
		})
	}
	return listing, nil
}

// AddRig binds a repository with the CLI's non-interactive setup,
// `bulletfarm rig add --rig-path=PATH ... --yes`, and returns its output.
// Values are passed as --flag=value so none can be read as another flag.
// The setup is not cancelled with the request: killed half-way it would
// leave the city's setup lock behind.
func (c *Client) AddRig(ctx context.Context, setup apigen.RigSetup) (string, error) {
	path := strings.TrimSpace(setup.Path)
	switch {
	case path == "":
		return "", rejected(ErrRigSetup, "enter the repository directory")
	case strings.ContainsAny(path, "\x00\n\r"):
		return "", rejected(ErrRigSetup, "the repository directory holds a line break")
	case !(path == "~" || strings.HasPrefix(path, "/") || strings.HasPrefix(path, "~/")):
		return "", rejected(ErrRigSetup, "enter an absolute repository directory, or one under ~/")
	case setup.Name != "" && !rigName.MatchString(setup.Name):
		return "", rejected(ErrRigSetup, "a rig name uses letters, digits, - or _ and starts with a letter or digit")
	case setup.Forge != "" && !setup.Forge.Valid():
		return "", rejected(ErrRigSetup, "the forge is github or gitlab")
	case setup.RunMode != "" && !setup.RunMode.Valid():
		return "", rejected(ErrRigSetup, "the run mode is manual or automatic")
	}
	args := []string{"bulletfarm", "rig", "add", "--rig-path=" + path}
	for _, opt := range []struct{ flag, label, value string }{
		{"--name", "the rig name", setup.Name}, {"--default-branch", "the default branch", setup.DefaultBranch},
		{"--worktree-base", "the worktree base", setup.WorktreeBase}, {"--forge", "the forge", string(setup.Forge)},
		{"--host", "the forge host", setup.Host}, {"--repo", "the repository", setup.Repository},
		{"--mode", "the run mode", string(setup.RunMode)},
	} {
		value := strings.TrimSpace(opt.value)
		if value == "" {
			continue
		}
		if strings.ContainsAny(value, "\x00\n\r") {
			return "", rejectedf(ErrRigSetup, "%s holds a line break", opt.label)
		}
		args = append(args, opt.flag+"="+value)
	}
	args = append(args, "--yes")
	ctx = gcexec.WithTimeout(context.WithoutCancel(ctx), rigSetupTimeout)
	out, err := c.run(ctx, "gc bulletfarm rig add", args...)
	if err != nil {
		return "", rigRefusal(err, "Could not add the rig", "gc bulletfarm rig add")
	}
	return strings.TrimSpace(string(out)), nil
}

// RemoveRig detaches a bound rig with `bulletfarm rig remove NAME`. It
// refuses a name that is not one of the city's project rigs, so gc never
// sees an unknown name and the city's HQ store is never detached.
func (c *Client) RemoveRig(ctx context.Context, name string) error {
	if !rigName.MatchString(name) {
		return rejected(ErrRigSetup, "a rig name uses letters, digits, - or _ and starts with a letter or digit")
	}
	listing, err := c.ListRigs(ctx)
	if err != nil {
		return err
	}
	found := false
	for _, rig := range listing.Rigs {
		found = found || rig.Name == name
	}
	if !found {
		return fmt.Errorf("rig %s: %w", name, ErrNotFound)
	}
	ctx = gcexec.WithTimeout(context.WithoutCancel(ctx), time.Minute)
	if _, err := c.run(ctx, "gc bulletfarm rig remove", "bulletfarm", "rig", "remove", name); err != nil {
		return rigRefusal(err, "Could not remove the rig", "gc bulletfarm rig remove")
	}
	return nil
}

// rigRefusal turns the rig verb's failure (exit 1 or 2: a refused setting,
// a repository the forge does not show, a failed setup preflight) into an
// ActionError that keeps the setup's standard output too: its summary and
// preflight say how far it got. Anything else stays an UpstreamError.
func rigRefusal(err error, lead, op string) error {
	var exit *gcexec.ExitError
	if !errors.As(err, &exit) || (exit.ExitCode != 1 && exit.ExitCode != 2) {
		return err
	}
	refusal := refused(ErrRigSetup, lead, op, exit)
	var action *ActionError
	if errors.As(refusal, &action) {
		if stdout := strings.TrimSpace(string(exit.Stdout)); stdout != "" {
			action.Detail += "\n\n" + stdout
		}
	}
	return refusal
}
