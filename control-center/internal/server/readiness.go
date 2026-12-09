package server

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// readinessSource runs one of the pack's readiness verbs through gc.
type readinessSource interface {
	ReadinessChecks(ctx context.Context, verb apigen.ReadinessSourceId) (bool, []apigen.ReadinessCheck, error)
}

// readinessVerbs are the sources Health › Readiness runs, in display order.
var readinessVerbs = []struct {
	id             apigen.ReadinessSourceId
	label, command string
}{
	{apigen.ReadinessDoctor, "Doctor", "bulletfarm doctor"},
	{apigen.ReadinessPreflight, "Preflight", "gc bulletfarm preflight"},
}

// readinessTracker holds the last doctor and preflight result in memory and
// runs them on demand, never on a page read. It is not stored: the checks
// describe this host at the moment they ran, and a restart forgets them.
type readinessTracker struct {
	mu    sync.Mutex
	state apigen.Readiness
	now   func() time.Time
}

func newReadinessTracker() *readinessTracker {
	t := &readinessTracker{now: func() time.Time { return time.Now().UTC() }}
	for _, verb := range readinessVerbs {
		t.state.Sources = append(t.state.Sources, apigen.ReadinessSource{
			Id: verb.id, Label: verb.label, Command: verb.command,
			State: apigen.ReadinessNotRun, Checks: []apigen.ReadinessCheck{},
		})
	}
	return t
}

// snapshot is a copy safe to encode while a run updates the state.
func (t *readinessTracker) snapshot() apigen.Readiness {
	t.mu.Lock()
	defer t.mu.Unlock()
	out := t.state
	out.Sources = slices.Clone(t.state.Sources)
	for i := range out.Sources {
		out.Sources[i].Checks = slices.Clone(out.Sources[i].Checks)
	}
	return out
}

// result is the outcome of the last finished run, which Health's state
// reflects; nil before the first. While a run is in progress it is still
// the last finished one's.
func (t *readinessTracker) result() *apigen.ReadinessResult {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.state.CheckedAt == nil || t.state.Ready == nil {
		return nil
	}
	out := &apigen.ReadinessResult{Ready: *t.state.Ready, CheckedAt: *t.state.CheckedAt,
		Summary: "Doctor and preflight passed every check."}
	if out.Ready {
		return out
	}
	var parts []string
	for _, s := range t.state.Sources {
		// A run in progress keeps the last run's checks, so they are counted
		// whatever the source's state.
		failed := 0
		for _, check := range s.Checks {
			if !check.Ok {
				failed++
			}
		}
		switch {
		case s.State == apigen.ReadinessUnavailable:
			parts = append(parts, s.Label+" could not run")
		case failed == 1:
			parts = append(parts, s.Label+": 1 check failed")
		case failed > 1:
			parts = append(parts, fmt.Sprintf("%s: %d checks failed", s.Label, failed))
		}
	}
	out.Summary = "The last readiness checks did not pass."
	if len(parts) > 0 {
		out.Summary = strings.Join(parts, "; ") + "."
	}
	return out
}

// start begins a run unless one is in progress, which the caller then joins.
// The verbs run concurrently and outlive the request that started them.
func (t *readinessTracker) start(ctx context.Context, source readinessSource) apigen.Readiness {
	t.mu.Lock()
	if t.state.Running {
		t.mu.Unlock()
		return t.snapshot()
	}
	started := t.now()
	t.state.Running = true
	t.state.StartedAt = &started
	for i := range t.state.Sources {
		t.state.Sources[i].State = apigen.ReadinessRunning
	}
	t.mu.Unlock()

	ctx = context.WithoutCancel(ctx)
	var wg sync.WaitGroup
	for i, verb := range readinessVerbs {
		wg.Add(1)
		go func() {
			defer wg.Done()
			ready, checks, err := source.ReadinessChecks(ctx, verb.id)
			t.finish(i, ready, checks, err)
		}()
	}
	go func() {
		wg.Wait()
		t.mu.Lock()
		finished := t.now()
		ready := true
		for _, s := range t.state.Sources {
			ready = ready && s.State == apigen.ReadinessReady
		}
		t.state.Running = false
		t.state.CheckedAt = &finished
		t.state.Ready = &ready
		t.mu.Unlock()
	}()
	return t.snapshot()
}

// finish records one verb's result.
func (t *readinessTracker) finish(i int, ready bool, checks []apigen.ReadinessCheck, err error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	at := t.now()
	s := &t.state.Sources[i]
	s.CheckedAt = &at
	s.Detail = ""
	switch {
	case err != nil:
		s.State = apigen.ReadinessUnavailable
		s.Checks = []apigen.ReadinessCheck{}
		s.Detail = readinessFailure(err)
	case ready:
		s.State = apigen.ReadinessReady
		s.Checks = checks
	default:
		s.State = apigen.ReadinessNotReady
		s.Checks = checks
	}
}

// readinessFailure is why a verb could not run, with gc's output.
func readinessFailure(err error) string {
	var up *livestate.UpstreamError
	if errors.As(err, &up) {
		return upstreamDetail(up)
	}
	return err.Error()
}

func (a *api) GetReadiness(context.Context, apigen.GetReadinessRequestObject) (apigen.GetReadinessResponseObject, error) {
	return apigen.GetReadiness200JSONResponse(a.readiness.snapshot()), nil
}

func (a *api) RunReadinessChecks(ctx context.Context, _ apigen.RunReadinessChecksRequestObject) (apigen.RunReadinessChecksResponseObject, error) {
	source, ok := a.source.(readinessSource)
	if !ok {
		return nil, errors.New("readiness checks unavailable")
	}
	return apigen.RunReadinessChecks202JSONResponse(a.readiness.start(ctx, source)), nil
}
