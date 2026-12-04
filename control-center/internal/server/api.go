package server

import (
	"context"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
	"github.com/npavlov/bulletfarm/control-center/internal/version"
)

// Pinger is the part of the store the API needs.
type Pinger interface {
	Ping(ctx context.Context) error
}

// api reads live state from the engine and completed history from SQLite.
type api struct {
	budgetChanged chan<- struct{}
	source        livestate.Source
	network       config.Config
	pairings      *auth.Pairings
	devices       DeviceDirectory
	sessions      *auth.Sessions
	store         Pinger
}

var _ apigen.StrictServerInterface = (*api)(nil)

const healthTimeout = 5 * time.Second

func (a *api) GetHealth(ctx context.Context, _ apigen.GetHealthRequestObject) (apigen.GetHealthResponseObject, error) {
	ctx, cancel := context.WithTimeout(ctx, healthTimeout)
	defer cancel()
	h := apigen.Health{Status: apigen.Ok, Version: version.Get().Version}

	if v, err := a.source.GCVersion(ctx); err != nil {
		h.Gc = apigen.DependencyStatus{Ok: false, Detail: err.Error()}
	} else if !versionAtLeast(v, livestate.MinGCVersion) {
		h.Gc = apigen.DependencyStatus{Ok: false, Version: v,
			Detail: "gc " + v + " is older than the supported minimum " + livestate.MinGCVersion}
	} else {
		h.Gc = apigen.DependencyStatus{Ok: true, Version: v}
	}

	if a.store == nil {
		h.Store = apigen.DependencyStatus{Ok: false, Detail: "store not open"}
	} else if err := a.store.Ping(ctx); err != nil {
		h.Store = apigen.DependencyStatus{Ok: false, Detail: err.Error()}
	} else {
		h.Store = apigen.DependencyStatus{Ok: true}
	}

	if !h.Gc.Ok || !h.Store.Ok {
		h.Status = apigen.Degraded
	}
	return apigen.GetHealth200JSONResponse(h), nil
}

func (a *api) ListRuns(ctx context.Context, req apigen.ListRunsRequestObject) (apigen.ListRunsResponseObject, error) {
	list := a.source.ListRuns
	if req.Params.FeaturesOnly {
		list = a.source.ListFeatures
	}
	runs, err := list(ctx)
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.ListRuns502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	return apigen.ListRuns200JSONResponse{Runs: runs}, nil
}

func (a *api) GetRun(ctx context.Context, req apigen.GetRunRequestObject) (apigen.GetRunResponseObject, error) {
	read := a.source.GetRun
	if req.Params.ProgressOnly {
		read = a.source.GetRunProgress
	}
	d, err := read(ctx, req.RunId)
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetRun404JSONResponse{Error: "not_found", Message: "No run with id " + strconv.Quote(req.RunId) + "."}, nil
	}
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.GetRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	if meter, ok := a.store.(interface {
		RunTokens(context.Context, string) (*int64, error)
	}); ok {
		d.Tokens, err = meter.RunTokens(ctx, req.RunId)
		if err != nil {
			return nil, err
		}
	}
	return apigen.GetRun200JSONResponse(d), nil
}

func (a *api) ListOrders(ctx context.Context, _ apigen.ListOrdersRequestObject) (apigen.ListOrdersResponseObject, error) {
	orders, err := a.source.ListOrders(ctx)
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.ListOrders502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	return apigen.ListOrders200JSONResponse{Orders: orders}, nil
}

// upstream converts a gc failure into the API's error body. Other errors
// (a cancelled request, a bug) are left for the 500 handler.
func upstream(err error) (apigen.Error, bool) {
	var up *livestate.UpstreamError
	if !errors.As(err, &up) {
		return apigen.Error{}, false
	}
	return apigen.Error{
		Error:   "gc_unavailable",
		Message: "Gas City could not be read: " + up.Error(),
	}, true
}

// versionAtLeast compares dotted numeric versions ("1.5.2" >= "1.5.1").
// A leading "v" and any pre-release or build suffix are ignored; an
// unparseable version is treated as new enough rather than blocking.
func versionAtLeast(have, want string) bool {
	parse := func(s string) ([3]int, bool) {
		var out [3]int
		s = strings.TrimPrefix(strings.TrimSpace(s), "v")
		if i := strings.IndexAny(s, "-+ "); i >= 0 {
			s = s[:i]
		}
		parts := strings.Split(s, ".")
		if len(parts) == 0 || len(parts) > 3 {
			return out, false
		}
		for i, p := range parts {
			n, err := strconv.Atoi(p)
			if err != nil {
				return out, false
			}
			out[i] = n
		}
		return out, true
	}
	h, ok1 := parse(have)
	w, ok2 := parse(want)
	if !ok1 || !ok2 {
		return true
	}
	for i := range h {
		if h[i] != w[i] {
			return h[i] > w[i]
		}
	}
	return true
}

func (a *api) networkSettings(next string) apigen.NetworkSettingsJSONResponse {
	return apigen.NetworkSettingsJSONResponse{
		CurrentListen: a.network.Listen, NextListen: next, StartupOverride: a.network.ListenOverride,
	}
}

func (a *api) GetNetwork(ctx context.Context, _ apigen.GetNetworkRequestObject) (apigen.GetNetworkResponseObject, error) {
	next, err := a.network.NextListen()
	if err != nil {
		return nil, err
	}
	return apigen.GetNetwork200JSONResponse{NetworkSettingsJSONResponse: a.networkSettings(next)}, nil
}

func (a *api) SetNetwork(ctx context.Context, req apigen.SetNetworkRequestObject) (apigen.SetNetworkResponseObject, error) {
	if req.Body == nil || !req.Body.Access.Valid() {
		return apigen.SetNetwork400JSONResponse{Error: "bad_request", Message: "Choose local or lan."}, nil
	}
	next, err := a.network.SaveNetwork(req.Body.Access == apigen.Lan)
	if errors.Is(err, config.ErrListenOverride) {
		return apigen.SetNetwork409JSONResponse{Error: "listen_override", Message: "Start with -listen city to use the saved network setting."}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.SetNetwork200JSONResponse{NetworkSettingsJSONResponse: a.networkSettings(next)}, nil
}
