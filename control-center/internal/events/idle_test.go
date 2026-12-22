package events

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// countedSource counts the reads of runs and of orders.
type countedSource struct {
	fakeSource
	runReads, orderReads int
}

func (c *countedSource) ListRuns(ctx context.Context) ([]apigen.Run, error) {
	c.runReads++
	return c.fakeSource.ListRuns(ctx)
}

func (c *countedSource) ListOrders(ctx context.Context) ([]apigen.Order, error) {
	c.orderReads++
	return c.fakeSource.ListOrders(ctx)
}

const orderNoise = `{"seq":7,"type":"order.fired","subject":"beads-health"}
{"seq":8,"type":"bead.closed","subject":"hq-1","payload":{"title":"order:beads-health","labels":["exec","order-tracking"]}}
{"seq":9,"type":"session.woke","subject":"s-1"}
`

func gcLog(t *testing.T) (*GCLog, func(string)) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "events.jsonl")
	if err := os.WriteFile(path, []byte(orderNoise), 0o600); err != nil {
		t.Fatal(err)
	}
	return &GCLog{Path: path}, func(text string) {
		file, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0o600)
		if err != nil {
			t.Fatal(err)
		}
		defer file.Close()
		if _, err := file.WriteString(text); err != nil {
			t.Fatal(err)
		}
	}
}

func run(state apigen.RunNextActionState, advance string) apigen.Run {
	return apigen.Run{Id: "r1", Kind: "feature", Status: "open", NextAction: apigen.RunNextAction{State: state, AdvanceBy: advance}}
}

// The recorded limits of an hour at the default interval: 720 looks. A run at
// work is read at every one; a city where nothing works reads its runs once a
// minute, whatever gc's own orders log meanwhile.
func TestQuietCityIsReadOnceAMinute(t *testing.T) {
	const looks, interval = 720, 5 * time.Second
	tests := []struct {
		name  string
		runs  []apigen.Run
		noLog bool
		want  int
	}{
		{"no run", nil, false, 61},
		{"waits for the operator", []apigen.Run{run("waiting", "Operator: approve the design or send it back")}, false, 61},
		{"stopped", []apigen.Run{run("blocked", "Operator: abort the run")}, false, 61},
		{"legacy convoy", []apigen.Run{{Id: "old", Kind: "legacy", Status: "open"}}, false, 61},
		{"at work", []apigen.Run{run("active", "Gas City")}, false, looks + 1},
		{"waits for another unit", []apigen.Run{run("waiting", "Gas City advances each unit after its recorded dependencies settle")}, false, looks + 1},
		{"no event log to tell of news", nil, true, looks + 1},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			log, write := gcLog(t)
			if test.noLog {
				log.Path += ".missing"
			}
			src := &countedSource{fakeSource: fakeSource{runs: test.runs, units: map[string][]apigen.Unit{}}}
			p := &Poller{Source: src, Broker: NewBroker(0), Changes: log}
			now := time.Now()
			p.step(context.Background(), now, true)
			for range looks {
				now = now.Add(interval)
				write(orderNoise)
				p.step(context.Background(), now, false)
			}
			if src.runReads != test.want {
				t.Errorf("runs read %d times, want %d", src.runReads, test.want)
			}
			if src.orderReads != 61 {
				t.Errorf("orders read %d times, want 61", src.orderReads)
			}
		})
	}
}

// A quiet city is read at once when gc logs a change of a bead or the city.
func TestQuietCityIsReadOnNews(t *testing.T) {
	log, write := gcLog(t)
	src := &countedSource{fakeSource: fakeSource{units: map[string][]apigen.Unit{}}}
	p := &Poller{Source: src, Broker: NewBroker(0), Changes: log}
	now := time.Now()
	p.step(context.Background(), now, true)
	for i, news := range []string{
		`{"seq":10,"type":"bead.created","subject":"app-1","payload":{"title":"Feature: export"}}` + "\n",
		`{"seq":11,"type":"city.suspended"}` + "\n",
	} {
		write(news[:20]) // gc is still writing the line
		p.step(context.Background(), now, false)
		if src.runReads != i+1 {
			t.Fatalf("read on half a line: %d reads", src.runReads)
		}
		write(news[20:])
		p.step(context.Background(), now, false)
		if src.runReads != i+2 {
			t.Fatalf("%q: %d reads, want %d", news, src.runReads, i+2)
		}
	}
	// gc starts a new log when the old one is full.
	if err := os.WriteFile(log.Path, []byte("{}\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if changed, ok := log.Changed(); !changed || !ok {
		t.Fatalf("new log: changed %v, ok %v", changed, ok)
	}
}

// A client that connects, and an operator's action, are answered with a read
// at once, not at the next turn of a slow poller.
func TestPollerReadsWhenWoken(t *testing.T) {
	b := NewBroker(0)
	src := &fakeSource{units: map[string][]apigen.Unit{}}
	p := &Poller{Source: src, Broker: b, Interval: time.Hour}
	p.Poll(context.Background())
	sub := b.Subscribe("")
	defer sub.Close()
	src.runs = []apigen.Run{{Id: "r1"}}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { defer close(done); p.Run(ctx) }()
	defer func() { cancel(); <-done }()
	for _, id := range []string{"r1", "r2"} {
		select {
		case ev := <-sub.Events:
			if ev.Type != apigen.RunAdded || ev.Key != id {
				t.Fatalf("event = %+v, want %s added", ev, id)
			}
		case <-time.After(5 * time.Second):
			t.Fatalf("%s was not read", id)
		}
		src.mu.Lock()
		src.runs = []apigen.Run{{Id: "r1"}, {Id: "r2"}}
		src.mu.Unlock()
		b.Wake()
	}
}

func TestUnwatchedBrokerWakesForItsFirstClient(t *testing.T) {
	b := NewBroker(0)
	if b.watched() {
		t.Fatal("watched without a client")
	}
	first := b.Subscribe("")
	select {
	case <-b.wake:
	default:
		t.Fatal("the first client did not wake the poller")
	}
	second := b.Subscribe("")
	select {
	case <-b.wake:
		t.Fatal("a second client asked for a read")
	default:
	}
	first.Close()
	second.Close()
	if b.watched() {
		t.Fatal("watched after every client left")
	}
}
