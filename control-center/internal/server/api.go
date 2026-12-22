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

type storageHealthReader interface {
	StorageHealth(ctx context.Context, cityDir, logPath string) apigen.StorageHealth
}

func unavailableStorage(detail string) apigen.StorageHealth {
	return apigen.StorageHealth{
		Status:    apigen.StorageUnavailable,
		CheckedAt: time.Now().UTC(),
		Database: apigen.DatabaseStorage{
			Status:        apigen.StorageUnavailable,
			Detail:        detail,
			ObjectsStatus: apigen.ObjectsUnavailable,
			Objects:       []apigen.DatabaseObject{},
			Growth:        apigen.StorageGrowth{Detail: detail},
		},
		Artifacts: apigen.ArtifactStorage{Status: apigen.StorageUnavailable, Detail: detail, Groups: []apigen.ArtifactGroup{}},
		Maintenance: apigen.MaintenanceState{
			HistoryRetention: "Unavailable while storage health cannot be read.",
			SampleRetention:  "Unavailable while storage health cannot be read.",
			LogRotation:      "Unavailable while storage health cannot be read.",
		},
	}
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
	logPath       string
	terminals     *terminalGrants
	attach        TerminalAttacher
	consoles      *consoleGrants
	console       ConsoleOpener
	readiness     *readinessTracker
	rig           RigContext
	rigs          *rigListCache
	runChecks     *liveCache[apigen.RunChecks]
	listChecks    *liveCache[apigen.RunChecksList]
	runUpdates    *liveCache[apigen.RunUpdateStatus]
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
	h.City = a.cityHealth(ctx, h.Gc)

	if a.store == nil {
		h.Store = apigen.DependencyStatus{Ok: false, Detail: "store not open"}
	} else if err := a.store.Ping(ctx); err != nil {
		h.Store = apigen.DependencyStatus{Ok: false, Detail: err.Error()}
	} else {
		h.Store = apigen.DependencyStatus{Ok: true}
	}

	if reader, ok := a.store.(storageHealthReader); ok && h.Store.Ok {
		h.Storage = reader.StorageHealth(ctx, a.network.CityDir, a.logPath)
	} else {
		detail := "Storage details require a control center store with health reporting."
		if !h.Store.Ok {
			detail = "Storage details are unavailable while SQLite is unhealthy: " + h.Store.Detail
		}
		h.Storage = unavailableStorage(detail)
	}

	if h.Gc.Ok {
		h.Halted = a.cityHalt(ctx)
	}
	if a.readiness != nil {
		h.Readiness = a.readiness.result()
	}

	if !h.Gc.Ok || !h.City.Ok || !h.Store.Ok || h.Storage.Status != apigen.StorageOK ||
		h.Halted != nil || (h.Readiness != nil && !h.Readiness.Ready) {
		h.Status = apigen.Degraded
	}
	return apigen.GetHealth200JSONResponse(h), nil
}

// cityHalt is why Gas City advances no work of the served rig now (a
// stopped or suspended city, a suspended rig), nil when it does or when the
// live-state source cannot tell.
func (a *api) cityHalt(ctx context.Context) *apigen.CityHalt {
	if reader, ok := a.source.(interface {
		CityHalt(context.Context) *apigen.CityHalt
	}); ok {
		return reader.CityHalt(ctx)
	}
	return nil
}

// cityHealth reads the city's live state through gc. A gc that answers its
// version can still fail every read (its controller or a store is down), and
// then every live view fails while gc itself looks fine.
func (a *api) cityHealth(ctx context.Context, gc apigen.DependencyStatus) apigen.DependencyStatus {
	if gc.Version == "" {
		return apigen.DependencyStatus{Ok: false, Detail: "Not checked: gc did not answer."}
	}
	reader, ok := a.source.(interface{ ReadCity(context.Context) error })
	if !ok {
		return apigen.DependencyStatus{Ok: true, Detail: "Not checked by this live-state source."}
	}
	if err := reader.ReadCity(ctx); err != nil {
		var up *livestate.UpstreamError
		if errors.As(err, &up) {
			return apigen.DependencyStatus{Ok: false, Detail: "Gas City could not be read: " + upstreamDetail(up)}
		}
		return apigen.DependencyStatus{Ok: false, Detail: "Gas City could not be read: " + err.Error()}
	}
	return apigen.DependencyStatus{Ok: true, Detail: "The rig's bead store answered a read."}
}

func (a *api) ListRuns(ctx context.Context, req apigen.ListRunsRequestObject) (apigen.ListRunsResponseObject, error) {
	var runs []apigen.Run
	var err error
	if req.Params.FeaturesOnly {
		runs, err = a.source.ListFeatures(ctx, req.Params.IncludeCompleted)
	} else if req.Params.Scope == apigen.ListRunsParamsScopeFinished {
		runs, err = a.source.ListFinishedRuns(ctx)
	} else {
		runs, err = a.source.ListRuns(ctx)
	}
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
		return apigen.GetRun404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.GetRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	if meter, ok := a.store.(interface {
		RunTokens(context.Context, string) (*int64, *int64, error)
	}); ok {
		d.Tokens, d.CacheReadTokens, err = meter.RunTokens(ctx, req.RunId)
		if err != nil {
			return nil, err
		}
	}
	return apigen.GetRun200JSONResponse(d), nil
}

func (a *api) GetRunChanges(ctx context.Context, req apigen.GetRunChangesRequestObject) (apigen.GetRunChangesResponseObject, error) {
	changes, err := a.source.GetRunChanges(ctx, req.RunId, req.Params.Path, req.Params.Context)
	if errors.Is(err, livestate.ErrInvalidChangeContext) {
		return apigen.GetRunChanges400JSONResponse{Error: "bad_request", Message: "Context must be 3 to 500 lines, or all."}, nil
	}
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetRunChanges404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if errors.Is(err, livestate.ErrInvalidChangePath) {
		return apigen.GetRunChanges400JSONResponse{Error: "bad_request", Message: "The requested path is not changed in this run."}, nil
	}
	if err != nil {
		if e, ok := upstream(err); ok {
			return apigen.GetRunChanges502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(e)}, nil
		}
		return nil, err
	}
	return apigen.GetRunChanges200JSONResponse(changes), nil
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

// upstream converts a gc failure into the API's error body: one sentence in
// Message, and gc's command, code and output in Detail. Other errors (a
// cancelled request, a bug) are left for the 500 handler.
func upstream(err error) (apigen.Error, bool) {
	var up *livestate.UpstreamError
	if !errors.As(err, &up) {
		return apigen.Error{}, false
	}
	message := "Gas City did not complete the request."
	if readOp(up.Op) {
		message = "Gas City could not be read."
	}
	return apigen.Error{Error: "gc_unavailable", Message: message, Detail: upstreamDetail(up)}, true
}

// noSuchRun is the API body of a read that names no run of this rig.
func noSuchRun(id string) apigen.Error {
	return apigen.Error{Error: "not_found", Message: "No run with id " + strconv.Quote(id) + "."}
}

// actionProblem is the API body for an action that was refused: the
// ActionError's one sentence and the verb's output kept apart, and the run a
// failed dispatch left behind. Other errors keep their text as the message.
func actionProblem(code string, err error) apigen.Error {
	var action *livestate.ActionError
	if errors.As(err, &action) {
		return apigen.Error{Error: code, Message: action.Message, Detail: action.Detail, RunId: action.RunID}
	}
	return apigen.Error{Error: code, Message: err.Error()}
}

// readOp reports whether a gc operation only reads state ("gc bd list",
// "gc version"), so the message can say "read" rather than "complete".
func readOp(op string) bool {
	for _, word := range strings.Fields(op) {
		switch word {
		case "list", "show", "status", "version", "reports":
			return true
		}
	}
	return false
}

// upstreamDetail is the failure as gc reported it: the error line, then any
// output it carries that the line does not already include.
func upstreamDetail(up *livestate.UpstreamError) string {
	detail := up.Error()
	if extra := strings.TrimSpace(up.Detail); extra != "" && !strings.Contains(detail, extra) {
		detail += "\n" + extra
	}
	return detail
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
