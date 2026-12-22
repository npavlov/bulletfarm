// Package events carries changes to live state to browsers as server-sent
// events. A Poller reads live state, diffs it against the previous read and
// publishes the differences to a Broker; the Broker keeps a bounded history
// so a client that reconnects with Last-Event-ID receives what it missed.
//
// Event ids have the form "<epoch>.<sequence>". The epoch identifies the
// server process, so an id from before a restart is recognised as foreign
// and answered with a resync instead of a wrong replay.
package events

import (
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// DefaultHistory is how many events a Broker keeps for replay.
const DefaultHistory = 1024

// subscriberBuffer is how many events may wait for one slow client before
// it is disconnected; it reconnects and is replayed from history.
const subscriberBuffer = 256

// Broker fans published events out to subscribers and keeps recent history.
type Broker struct {
	mu      sync.Mutex
	epoch   string
	seq     uint64
	history []apigen.StateEvent // ring, oldest first after trimming
	max     int
	subs    map[*subscription]struct{}
	closed  bool
	now     func() time.Time
	wake    chan struct{}
}

type subscription struct {
	ch chan apigen.StateEvent
}

// NewBroker returns a Broker keeping up to history events (DefaultHistory
// when history <= 0).
func NewBroker(history int) *Broker {
	if history <= 0 {
		history = DefaultHistory
	}
	return &Broker{
		epoch: strconv.FormatInt(time.Now().UnixMilli(), 36),
		max:   history,
		subs:  map[*subscription]struct{}{},
		now:   time.Now,
		wake:  make(chan struct{}, 1),
	}
}

// Wake asks the poller to read live state now: a client arrived, or someone
// acted on a run. Calls before the read count as one.
func (b *Broker) Wake() {
	select {
	case b.wake <- struct{}{}:
	default:
	}
}

// watched reports whether any client follows the stream.
func (b *Broker) watched() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return len(b.subs) > 0
}

func (b *Broker) idFor(seq uint64) string {
	return b.epoch + "." + strconv.FormatUint(seq, 10)
}

// Publish assigns ids and timestamps to events, records them and delivers
// them to every subscriber.
func (b *Broker) Publish(evts ...apigen.StateEvent) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.closed {
		return
	}
	for _, ev := range evts {
		b.seq++
		ev.Id = b.idFor(b.seq)
		if ev.At.IsZero() {
			ev.At = b.now().UTC()
		}
		b.history = append(b.history, ev)
		if len(b.history) > b.max {
			b.history = append(b.history[:0:0], b.history[len(b.history)-b.max:]...)
		}
		for s := range b.subs {
			select {
			case s.ch <- ev:
			default:
				// Too slow: drop it. Its stream ends and the client
				// reconnects with the last id it saw.
				delete(b.subs, s)
				close(s.ch)
			}
		}
	}
}

// Subscription is one client's view of the stream.
type Subscription struct {
	// Replay holds the missed events to send before anything from Events.
	Replay []apigen.StateEvent
	// Resync is set when the missed events are no longer known; the client
	// must refetch. ResyncID is the id to give the resync event.
	Resync   bool
	ResyncID string
	// Events delivers new events; it is closed when the client is too slow
	// or the broker closes.
	Events <-chan apigen.StateEvent
	cancel func()
}

// Close stops delivery. It is safe to call more than once.
func (s *Subscription) Close() { s.cancel() }

// Subscribe registers a client that last saw lastID ("" for a new client).
func (b *Broker) Subscribe(lastID string) *Subscription {
	b.mu.Lock()
	defer b.mu.Unlock()
	sub := &subscription{ch: make(chan apigen.StateEvent, subscriberBuffer)}
	out := &Subscription{Events: sub.ch}
	if b.closed {
		close(sub.ch)
		out.cancel = func() {}
		return out
	}
	if len(b.subs) == 0 {
		b.Wake()
	}
	b.subs[sub] = struct{}{}
	var once sync.Once
	out.cancel = func() {
		once.Do(func() {
			b.mu.Lock()
			defer b.mu.Unlock()
			if _, ok := b.subs[sub]; ok {
				delete(b.subs, sub)
				close(sub.ch)
			}
		})
	}
	if lastID == "" {
		return out
	}
	replay, ok := b.since(lastID)
	if !ok {
		out.Resync = true
		out.ResyncID = b.idFor(b.seq)
		return out
	}
	out.Replay = replay
	return out
}

// since returns the events after lastID, or false when lastID is foreign
// or older than the retained history.
func (b *Broker) since(lastID string) ([]apigen.StateEvent, bool) {
	epoch, seqStr, found := strings.Cut(lastID, ".")
	if !found || epoch != b.epoch {
		return nil, false
	}
	seq, err := strconv.ParseUint(seqStr, 10, 64)
	if err != nil || seq > b.seq {
		return nil, false
	}
	oldest := b.seq - uint64(len(b.history)) // sequence just before history[0]
	if seq < oldest {
		return nil, false
	}
	skip := int(seq - oldest)
	return append([]apigen.StateEvent(nil), b.history[skip:]...), true
}

// Close ends every subscription; later publishes are dropped.
func (b *Broker) Close() {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.closed {
		return
	}
	b.closed = true
	for s := range b.subs {
		delete(b.subs, s)
		close(s.ch)
	}
}
