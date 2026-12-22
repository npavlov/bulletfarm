package events

import (
	"context"
	"errors"
	"log/slog"
	"reflect"
	"sort"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// Source exposes the native collections that can appear in stream events.
type Source interface {
	ListRuns(context.Context) ([]apigen.Run, error)
	GetRunUnits(context.Context, string) ([]apigen.Unit, error)
	ListOrders(context.Context) ([]apigen.Order, error)
}

// Poller reads live state on an interval and publishes what changed.
//
// It keeps only the previous read, in memory, to diff against. That copy
// is never served: the HTTP API reads gc directly, so the poller cannot
// become a second authority. The first successful read sets the baseline
// and publishes nothing; clients load lists over HTTP, then follow changes.
//
// A read starts several gc and bd processes, so Run spends them where they
// tell someone something: every Interval while a run is at work, every
// quietInterval while every run waits for the operator or none is open, and
// never while no client follows the stream. A change gc logs, an operator's
// action and a client that connects are read at once.
type Poller struct {
	Source   Source
	Broker   *Broker
	Interval time.Duration
	Logger   *slog.Logger
	// Changes tells when a quiet city has news. Without it, or without a log
	// to read, the poller does not slow down.
	Changes *GCLog

	primed  bool
	failing bool
	runs    map[string]apigen.Run
	units   map[string]apigen.Unit
	orders  map[string]apigen.Order

	readAt   time.Time
	ordersAt time.Time
}

const (
	// quietInterval is how often runs are read while none is at work.
	quietInterval = time.Minute
	// ordersInterval is how often the orders are read: they change only by an
	// operator's hand, and the panel's own changes wake the poller.
	ordersInterval = time.Minute
)

// Run polls until ctx is done.
func (p *Poller) Run(ctx context.Context) {
	interval := p.Interval
	if interval <= 0 {
		interval = 5 * time.Second
	}
	p.step(ctx, time.Now(), true)
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-p.Broker.wake:
			if p.Broker.watched() {
				p.step(ctx, time.Now(), true)
			}
		case <-t.C:
			if p.Broker.watched() {
				p.step(ctx, time.Now(), false)
			}
		}
	}
}

// step reads live state if it is due at now, or if asked to.
func (p *Poller) step(ctx context.Context, now time.Time, asked bool) {
	news, logged := true, false
	if p.Changes != nil {
		news, logged = p.Changes.Changed()
	}
	quiet := logged && !news && p.primed && !p.failing && !working(p.runs)
	if !asked && quiet && now.Sub(p.readAt) < quietInterval {
		return
	}
	p.readAt = now
	withOrders := asked || p.orders == nil || now.Sub(p.ordersAt) >= ordersInterval
	if withOrders {
		p.ordersAt = now
	}
	p.poll(ctx, withOrders)
}

// working reports a run that can advance without the operator. Anything that
// does not clearly wait for a person counts.
func working(runs map[string]apigen.Run) bool {
	for _, run := range runs {
		next := run.NextAction
		switch {
		case run.Kind == "legacy" || run.Status == "closed" || next.State == "completed" || next.State == "blocked":
		case next.State == "waiting" && strings.HasPrefix(next.AdvanceBy, "Operator"):
		default:
			return true
		}
	}
	return false
}

func (p *Poller) log() *slog.Logger {
	if p.Logger != nil {
		return p.Logger
	}
	return slog.Default()
}

// Poll performs one read of everything and publishes the differences.
func (p *Poller) Poll(ctx context.Context) { p.poll(ctx, true) }

func (p *Poller) poll(ctx context.Context, withOrders bool) {
	runs, units, orders, err := p.read(ctx, withOrders)
	if ctx.Err() != nil {
		return
	}
	if err != nil {
		// Keep the previous state: a failed read says nothing about what
		// exists, so it must not be published as removals.
		if !p.failing {
			p.failing = true
			p.log().Warn("live state read failed", "err", err)
			p.Broker.Publish(apigen.StateEvent{Type: apigen.SourceError, Message: err.Error()})
		}
		return
	}
	if p.failing {
		p.failing = false
		p.log().Info("live state read recovered")
		p.Broker.Publish(apigen.StateEvent{Type: apigen.SourceRecovered})
	}
	if !p.primed {
		p.runs, p.units, p.orders, p.primed = runs, units, orders, true
		return
	}
	var evts []apigen.StateEvent
	evts = append(evts, diff(p.runs, runs, apigen.RunAdded, apigen.RunUpdated, apigen.RunRemoved,
		func(ev *apigen.StateEvent, v apigen.Run) { ev.Run = &v })...)
	evts = append(evts, diff(p.units, units, apigen.UnitAdded, apigen.UnitUpdated, apigen.UnitRemoved,
		func(ev *apigen.StateEvent, v apigen.Unit) { ev.Unit = &v })...)
	evts = append(evts, diff(p.orders, orders, apigen.OrderAdded, apigen.OrderUpdated, apigen.OrderRemoved,
		func(ev *apigen.StateEvent, v apigen.Order) { ev.Order = &v })...)
	p.runs, p.units, p.orders = runs, units, orders
	if len(evts) > 0 {
		p.Broker.Publish(evts...)
	}
}

// batchSource reads every open run's units together, with a number of gc
// calls that does not grow with the number of runs.
type batchSource interface {
	RunsAndUnits(context.Context) ([]apigen.Run, []apigen.Unit, error)
}

func (p *Poller) read(ctx context.Context, withOrders bool) (map[string]apigen.Run, map[string]apigen.Unit, map[string]apigen.Order, error) {
	runs := map[string]apigen.Run{}
	units := map[string]apigen.Unit{}
	if batch, ok := p.Source.(batchSource); ok {
		runList, unitList, err := batch.RunsAndUnits(ctx)
		if err != nil {
			return nil, nil, nil, err
		}
		for _, r := range runList {
			runs[r.Id] = r
		}
		for _, u := range unitList {
			units[u.Id] = u
		}
	} else {
		runList, err := p.Source.ListRuns(ctx)
		if err != nil {
			return nil, nil, nil, err
		}
		for _, r := range runList {
			runs[r.Id] = r
			unitList, err := p.Source.GetRunUnits(ctx, r.Id)
			switch {
			case errors.Is(err, livestate.ErrNotFound):
				continue // closed between the two reads
			case err != nil:
				return nil, nil, nil, err
			}
			for _, u := range unitList {
				units[u.Id] = u
			}
		}
	}
	if !withOrders {
		return runs, units, p.orders, nil
	}
	orderList, err := p.Source.ListOrders(ctx)
	if err != nil {
		return nil, nil, nil, err
	}
	orders := make(map[string]apigen.Order, len(orderList))
	for _, o := range orderList {
		orders[o.ScopedName] = o
	}
	return runs, units, orders, nil
}

// diff returns added, updated and removed events in key order, so output
// is deterministic.
func diff[T any](prev, next map[string]T, added, updated, removed apigen.StateEventType,
	set func(*apigen.StateEvent, T)) []apigen.StateEvent {
	var out []apigen.StateEvent
	for _, k := range sortedKeys(next) {
		v := next[k]
		old, existed := prev[k]
		switch {
		case !existed:
			ev := apigen.StateEvent{Type: added, Key: k}
			set(&ev, v)
			out = append(out, ev)
		case !reflect.DeepEqual(old, v):
			ev := apigen.StateEvent{Type: updated, Key: k}
			set(&ev, v)
			out = append(out, ev)
		}
	}
	for _, k := range sortedKeys(prev) {
		if _, ok := next[k]; !ok {
			out = append(out, apigen.StateEvent{Type: removed, Key: k})
		}
	}
	return out
}

func sortedKeys[T any](m map[string]T) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
