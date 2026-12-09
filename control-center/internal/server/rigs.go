package server

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// RigContext is the rig the service serves and how it was chosen at start.
// The service reads one rig's bead store for its whole life: switching rigs
// means starting it again with another.
type RigContext struct {
	Name      string
	Selection apigen.ServiceContextRigSelection
}

// cityName keeps the city name gc reported: it does not change while the
// service runs, and the shell asks for it on every page load.
type cityName struct {
	mu   sync.Mutex
	name string
}

func (c *cityName) get() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.name
}

func (c *cityName) set(name string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.name = name
}

func (a *api) GetServiceContext(ctx context.Context, _ apigen.GetServiceContextRequestObject) (apigen.GetServiceContextResponseObject, error) {
	city := a.network.CityDir
	out := apigen.ServiceContext{CityPath: city, Rig: a.rig.Name, RigSelection: a.rig.Selection}
	if out.Rig == "" || out.RigSelection == "" {
		out.Rig, out.RigSelection = "", apigen.RigSelectionNone
	}
	if out.CityName = a.cityName.get(); out.CityName == "" {
		out.CityName = configuredCityName(city)
	}
	if out.CityName == "" {
		readCtx, cancel := context.WithTimeout(ctx, healthTimeout)
		listing, err := a.source.ListRigs(readCtx)
		cancel()
		if err == nil && listing.CityName != "" {
			out.CityName = listing.CityName
			a.cityName.set(listing.CityName)
		}
	}
	if out.CityName == "" && city != "" {
		out.CityName = filepath.Base(city)
	}
	out.ChangeRig = changeRigSentence(city)
	return apigen.GetServiceContext200JSONResponse(out), nil
}

// configuredCityName is the name Gas City gives the city: workspace_name in
// the machine-local .gc/site.toml, else name in city.toml's [workspace]. It
// is read from the files because `gc rig list` can take longer than a
// request may wait, and the directory's name is not the city's name.
func configuredCityName(city string) string {
	if city == "" {
		return ""
	}
	if name := tomlString(filepath.Join(city, ".gc", "site.toml"), "", "workspace_name"); name != "" {
		return name
	}
	return tomlString(filepath.Join(city, "city.toml"), "workspace", "name")
}

var tomlKeyValue = regexp.MustCompile(`^([A-Za-z0-9_-]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|'([^']*)')\s*(?:#.*)?$`)

// tomlString reads the one-line string value of KEY in TABLE ("" for the
// top level) of a TOML file; empty when the file, table or key is missing.
func tomlString(path, table, key string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	current := ""
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") {
			current, _, _ = strings.Cut(line, "#")
			current = strings.TrimSpace(strings.Trim(strings.TrimSpace(current), "[]"))
			continue
		}
		m := tomlKeyValue.FindStringSubmatchIndex(line)
		if m == nil || current != table || line[m[2]:m[3]] != key {
			continue
		}
		if m[6] >= 0 { // a 'literal string'
			return strings.TrimSpace(line[m[6]:m[7]])
		}
		value, err := strconv.Unquote(`"` + line[m[4]:m[5]] + `"`)
		if err != nil {
			return ""
		}
		return strings.TrimSpace(value)
	}
	return ""
}

var shellSafe = regexp.MustCompile(`^[A-Za-z0-9_./~:@%+=-]+$`)

// changeRigSentence tells a person how to serve another rig: the service
// takes its rig at start, so it is reinstalled (or restarted) with -rig.
func changeRigSentence(city string) string {
	cityArg := "-city CITY"
	if city != "" {
		quoted := city
		if !shellSafe.MatchString(city) {
			quoted = "'" + strings.ReplaceAll(city, "'", `'\''`) + "'"
		}
		cityArg = "-city " + quoted
	}
	return "The control center serves one rig, chosen when it starts. To serve another, run bulletfarm-cc service install " +
		cityArg + " -rig NAME (or start it with -rig NAME)."
}

func (a *api) ListRigs(ctx context.Context, _ apigen.ListRigsRequestObject) (apigen.ListRigsResponseObject, error) {
	listing, err := a.source.ListRigs(ctx)
	if e, ok := upstream(err); ok {
		return apigen.ListRigs502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.ListRigs200JSONResponse{CityName: listing.CityName, CityPath: listing.CityPath, Rigs: listing.Rigs}, nil
}

func (a *api) AddRig(ctx context.Context, req apigen.AddRigRequestObject) (apigen.AddRigResponseObject, error) {
	if req.Body == nil {
		return apigen.AddRig400JSONResponse{Error: "invalid_rig", Message: "Enter the repository directory."}, nil
	}
	output, err := a.source.AddRig(ctx, *req.Body)
	if errors.Is(err, livestate.ErrRigSetup) {
		return apigen.AddRig400JSONResponse(actionProblem("invalid_rig", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.AddRig502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.AddRig201JSONResponse{Name: strings.TrimSpace(req.Body.Name), Output: output}, nil
}

func (a *api) RemoveRig(ctx context.Context, req apigen.RemoveRigRequestObject) (apigen.RemoveRigResponseObject, error) {
	err := a.source.RemoveRig(ctx, req.Name)
	switch {
	case errors.Is(err, livestate.ErrNotFound):
		return apigen.RemoveRig404JSONResponse{Error: "not_found", Message: "No project rig named " + req.Name + " is bound to the city."}, nil
	case errors.Is(err, livestate.ErrRigSetup):
		return apigen.RemoveRig400JSONResponse(actionProblem("invalid_rig", err)), nil
	}
	if e, ok := upstream(err); ok {
		return apigen.RemoveRig502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.RemoveRig204Response{}, nil
}
