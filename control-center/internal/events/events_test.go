package events

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

func TestBrokerReplayAfterLastID(t *testing.T) {
	b := NewBroker(10)
	b.Publish(apigen.StateEvent{Type: apigen.RunAdded, Key: "a"},
		apigen.StateEvent{Type: apigen.RunAdded, Key: "b"},
		apigen.StateEvent{Type: apigen.RunAdded, Key: "c"})
	first := b.history[0].Id

	sub := b.Subscribe(first)
	defer sub.Close()
	if sub.Resync {
		t.Fatal("unexpected resync")
	}
	if len(sub.Replay) != 2 || sub.Replay[0].Key != "b" || sub.Replay[1].Key != "c" {
		t.Fatalf("replay = %+v", sub.Replay)
	}

	b.Publish(apigen.StateEvent{Type: apigen.RunRemoved, Key: "a"})
	select {
	case ev := <-sub.Events:
		if ev.Key != "a" || ev.Type != apigen.RunRemoved || ev.At.IsZero() {
			t.Fatalf("live event = %+v", ev)
		}
	case <-time.After(time.Second):
		t.Fatal("no live event")
	}
}

func TestBrokerLatestIDReplaysNothing(t *testing.T) {
	b := NewBroker(10)
	b.Publish(apigen.StateEvent{Type: apigen.RunAdded, Key: "a"})
	sub := b.Subscribe(b.history[0].Id)
	defer sub.Close()
	if sub.Resync || len(sub.Replay) != 0 {
		t.Fatalf("resync=%v replay=%v", sub.Resync, sub.Replay)
	}
}

func TestBrokerResync(t *testing.T) {
	b := NewBroker(2)
	for i := 0; i < 5; i++ {
		b.Publish(apigen.StateEvent{Type: apigen.RunAdded})
	}
	cases := map[string]string{
		"evicted":       b.epoch + ".1",
		"other process": "zzz.3",
		"future":        b.epoch + ".99",
		"garbage":       "nonsense",
	}
	for name, id := range cases {
		sub := b.Subscribe(id)
		if !sub.Resync || sub.ResyncID != b.epoch+".5" {
			t.Errorf("%s: resync=%v id=%q", name, sub.Resync, sub.ResyncID)
		}
		sub.Close()
	}
	// The oldest retained boundary still replays.
	sub := b.Subscribe(b.epoch + ".3")
	defer sub.Close()
	if sub.Resync || len(sub.Replay) != 2 {
		t.Fatalf("boundary: resync=%v replay=%d", sub.Resync, len(sub.Replay))
	}
}

func TestBrokerDropsSlowSubscriber(t *testing.T) {
	b := NewBroker(0)
	sub := b.Subscribe("")
	for i := 0; i < subscriberBuffer+1; i++ {
		b.Publish(apigen.StateEvent{Type: apigen.RunUpdated})
	}
	n := 0
	for range sub.Events {
		n++
	}
	if n != subscriberBuffer {
		t.Fatalf("drained %d events before close, want %d", n, subscriberBuffer)
	}
	sub.Close() // must not panic after the broker closed it
}

func TestBrokerClose(t *testing.T) {
	b := NewBroker(0)
	sub := b.Subscribe("")
	b.Close()
	if _, ok := <-sub.Events; ok {
		t.Fatal("channel still open after Close")
	}
	b.Publish(apigen.StateEvent{Type: apigen.RunAdded}) // no panic
	late := b.Subscribe("")
	if _, ok := <-late.Events; ok {
		t.Fatal("subscription after Close must be closed")
	}
}

type sseEvent struct {
	id, event, data string
}

func readEvents(t *testing.T, sc *bufio.Scanner, n int) []sseEvent {
	t.Helper()
	var out []sseEvent
	var cur sseEvent
	for len(out) < n && sc.Scan() {
		line := sc.Text()
		switch {
		case line == "":
			if cur.event != "" {
				out = append(out, cur)
			}
			cur = sseEvent{}
		case strings.HasPrefix(line, "id: "):
			cur.id = strings.TrimPrefix(line, "id: ")
		case strings.HasPrefix(line, "event: "):
			cur.event = strings.TrimPrefix(line, "event: ")
		case strings.HasPrefix(line, "data: "):
			cur.data = strings.TrimPrefix(line, "data: ")
		}
	}
	if len(out) < n {
		t.Fatalf("read %d events, want %d (err %v)", len(out), n, sc.Err())
	}
	return out
}

func TestSSEHandlerStreamsAndReplays(t *testing.T) {
	b := NewBroker(10)
	b.Publish(apigen.StateEvent{Type: apigen.RunAdded, Key: "r1"})
	first := b.history[0].Id
	b.Publish(apigen.StateEvent{Type: apigen.RunUpdated, Key: "r1"})

	srv := httptest.NewServer(&Handler{Broker: b, KeepAlive: time.Hour})
	defer srv.Close()

	req, _ := http.NewRequest(http.MethodGet, srv.URL, nil)
	req.Header.Set("Last-Event-ID", first)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if ct := resp.Header.Get("Content-Type"); ct != "text/event-stream" {
		t.Fatalf("content type %q", ct)
	}
	sc := bufio.NewScanner(resp.Body)

	got := readEvents(t, sc, 1)
	if got[0].event != "run.updated" || got[0].id != b.epoch+".2" {
		t.Fatalf("replayed %+v", got[0])
	}
	var ev apigen.StateEvent
	if err := json.Unmarshal([]byte(got[0].data), &ev); err != nil || ev.Key != "r1" {
		t.Fatalf("data %q: %v", got[0].data, err)
	}

	b.Publish(apigen.StateEvent{Type: apigen.RunRemoved, Key: "r1"})
	got = readEvents(t, sc, 1)
	if got[0].event != "run.removed" || got[0].id != b.epoch+".3" {
		t.Fatalf("live %+v", got[0])
	}
}

func TestSSEHandlerResyncViaQuery(t *testing.T) {
	b := NewBroker(10)
	srv := httptest.NewServer(&Handler{Broker: b, KeepAlive: time.Hour})
	defer srv.Close()
	resp, err := http.Get(srv.URL + "?lastEventId=old.7")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	got := readEvents(t, bufio.NewScanner(resp.Body), 1)
	if got[0].event != "resync" {
		t.Fatalf("want resync, got %+v", got[0])
	}
}

func TestSSEHandlerKeepAlive(t *testing.T) {
	b := NewBroker(10)
	srv := httptest.NewServer(&Handler{Broker: b, KeepAlive: 20 * time.Millisecond})
	defer srv.Close()
	resp, err := http.Get(srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	sc := bufio.NewScanner(resp.Body)
	for sc.Scan() {
		if sc.Text() == ": keep-alive" {
			return
		}
	}
	t.Fatal("no keep-alive comment")
}

// fakeSource holds the native records a poll can publish.
type fakeSource struct {
	mu     sync.Mutex
	runs   []apigen.Run
	units  map[string][]apigen.Unit
	orders []apigen.Order
	err    error
}

func (f *fakeSource) ListRuns(context.Context) ([]apigen.Run, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]apigen.Run(nil), f.runs...), f.err
}

func (f *fakeSource) GetRunUnits(_ context.Context, id string) ([]apigen.Unit, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, run := range f.runs {
		if run.Id == id {
			return f.units[id], nil
		}
	}
	return nil, livestate.ErrNotFound
}

func (f *fakeSource) ListOrders(context.Context) ([]apigen.Order, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]apigen.Order(nil), f.orders...), f.err
}

func drain(sub *Subscription) []apigen.StateEvent {
	var out []apigen.StateEvent
	for {
		select {
		case ev := <-sub.Events:
			out = append(out, ev)
		default:
			return out
		}
	}
}

func types(evts []apigen.StateEvent) string {
	s := make([]string, len(evts))
	for i, e := range evts {
		s[i] = string(e.Type) + ":" + e.Key
	}
	return strings.Join(s, " ")
}

func TestPollerDiffs(t *testing.T) {
	src := &fakeSource{
		runs:   []apigen.Run{{Id: "r1", Status: "open"}},
		units:  map[string][]apigen.Unit{"r1": {{Id: "u1", RunId: "r1", Status: "open"}}},
		orders: []apigen.Order{{ScopedName: "o1", Enabled: true}},
	}
	b := NewBroker(0)
	sub := b.Subscribe("")
	defer sub.Close()
	p := &Poller{Source: src, Broker: b}
	ctx := context.Background()

	p.Poll(ctx)
	if got := drain(sub); len(got) != 0 {
		t.Fatalf("baseline published %s", types(got))
	}

	src.mu.Lock()
	src.runs = []apigen.Run{{Id: "r1", Status: "open", Progress: apigen.Progress{Closed: 1, Total: 2}}, {Id: "r2", Status: "open"}}
	src.units["r1"] = []apigen.Unit{{Id: "u1", RunId: "r1", Status: "closed"}, {Id: "u2", RunId: "r1", Status: "open"}}
	src.orders = []apigen.Order{{ScopedName: "o2"}}
	src.mu.Unlock()

	p.Poll(ctx)
	got := drain(sub)
	// Within a kind, adds and updates come in key order, removals last.
	want := "run.updated:r1 run.added:r2 unit.updated:u1 unit.added:u2 order.added:o2 order.removed:o1"
	if g := types(got); g != want {
		t.Fatalf("events = %s, want %s", g, want)
	}
	if got[0].Run == nil || got[0].Run.Progress.Closed != 1 {
		t.Fatalf("run payload missing: %+v", got[0])
	}

	p.Poll(ctx)
	if got := drain(sub); len(got) != 0 {
		t.Fatalf("no change published %s", types(got))
	}
}

// batchFake reads every run's units at once and fails a per-run read, so a
// test sees which one the poller used.
type batchFake struct{ *fakeSource }

func (f batchFake) GetRunUnits(context.Context, string) ([]apigen.Unit, error) {
	return nil, errors.New("read per run")
}

func (f batchFake) RunsAndUnits(ctx context.Context) ([]apigen.Run, []apigen.Unit, error) {
	runs, err := f.ListRuns(ctx)
	f.mu.Lock()
	defer f.mu.Unlock()
	var units []apigen.Unit
	for _, run := range runs {
		units = append(units, f.units[run.Id]...)
	}
	return runs, units, err
}

func TestPollerReadsUnitsInOneBatchWhenOffered(t *testing.T) {
	src := batchFake{&fakeSource{
		runs:  []apigen.Run{{Id: "r1", Status: "open"}, {Id: "r2", Status: "open"}},
		units: map[string][]apigen.Unit{"r1": {{Id: "u1", RunId: "r1", Status: "open"}}},
	}}
	b := NewBroker(0)
	sub := b.Subscribe("")
	defer sub.Close()
	p := &Poller{Source: src, Broker: b}
	ctx := context.Background()
	p.Poll(ctx)
	src.mu.Lock()
	src.units["r2"] = []apigen.Unit{{Id: "u2", RunId: "r2", Status: "open"}}
	src.mu.Unlock()
	p.Poll(ctx)
	if g := types(drain(sub)); g != "unit.added:u2" {
		t.Fatalf("events = %q", g)
	}
}

func TestPollerSourceErrorKeepsState(t *testing.T) {
	src := &fakeSource{runs: []apigen.Run{{Id: "r1"}}, units: map[string][]apigen.Unit{}}
	b := NewBroker(0)
	sub := b.Subscribe("")
	defer sub.Close()
	p := &Poller{Source: src, Broker: b}
	ctx := context.Background()
	p.Poll(ctx)

	src.mu.Lock()
	src.err = errors.New("gc exploded")
	src.mu.Unlock()
	p.Poll(ctx)
	p.Poll(ctx)
	if g := types(drain(sub)); g != "source.error:" {
		t.Fatalf("want one source.error, got %q", g)
	}

	src.mu.Lock()
	src.err = nil
	src.mu.Unlock()
	p.Poll(ctx)
	if g := types(drain(sub)); g != "source.recovered:" {
		t.Fatalf("want only recovery (no removals), got %q", g)
	}
}

func TestPollerRunStopsOnCancel(t *testing.T) {
	src := &fakeSource{units: map[string][]apigen.Unit{}}
	p := &Poller{Source: src, Broker: NewBroker(0), Interval: time.Millisecond}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { p.Run(ctx); close(done) }()
	time.Sleep(10 * time.Millisecond)
	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("poller did not stop")
	}
}
