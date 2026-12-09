package server

import (
	"context"
	"errors"
	"path/filepath"
	"regexp"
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
