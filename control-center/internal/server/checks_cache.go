package server

import (
	"context"
	"sync"
	"time"
)

const (
	// runChecksTTL and listChecksTTL are how long a forge answer is served
	// again: every open panel and agent shares one read, and a rate limit is
	// not answered with more requests.
	runChecksTTL  = 30 * time.Second
	listChecksTTL = time.Minute
	// checksReadTimeout bounds a read that outlives the request it started for.
	checksReadTimeout = 90 * time.Second
)

// liveCache keeps answers of a slow outside source in memory for a short
// time, with at most one read per key at a time. Failed reads are not kept.
type liveCache[T any] struct {
	ttl time.Duration
	now func() time.Time

	mu      sync.Mutex
	entries map[string]*liveEntry[T]
}

// liveEntry is one read; value, err and at are valid once done is closed.
type liveEntry[T any] struct {
	done  chan struct{}
	value T
	err   error
	at    time.Time
}

func newLiveCache[T any](ttl time.Duration) *liveCache[T] {
	return &liveCache[T]{ttl: ttl, now: time.Now, entries: map[string]*liveEntry[T]{}}
}

// get returns the answer for key, reading it when there is none younger than
// the TTL or when fresh asks for a new one. It joins a read in progress.
func (c *liveCache[T]) get(ctx context.Context, key string, fresh bool, read func(context.Context) (T, error)) (T, error) {
	c.mu.Lock()
	entry := c.entries[key]
	if entry != nil {
		select {
		case <-entry.done:
			if fresh || entry.err != nil || c.now().Sub(entry.at) >= c.ttl {
				entry = nil
			}
		default:
		}
	}
	if entry == nil {
		c.dropExpired()
		entry = &liveEntry[T]{done: make(chan struct{})}
		c.entries[key] = entry
		go func() {
			readCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), checksReadTimeout)
			defer cancel()
			value, err := read(readCtx)
			c.mu.Lock()
			entry.value, entry.err, entry.at = value, err, c.now()
			c.mu.Unlock()
			close(entry.done)
		}()
	}
	c.mu.Unlock()
	select {
	case <-entry.done:
		return entry.value, entry.err
	case <-ctx.Done():
		var none T
		return none, ctx.Err()
	}
}

// dropExpired forgets finished entries past the TTL. Callers hold c.mu.
func (c *liveCache[T]) dropExpired() {
	for key, entry := range c.entries {
		select {
		case <-entry.done:
			if c.now().Sub(entry.at) >= c.ttl {
				delete(c.entries, key)
			}
		default:
		}
	}
}

// forget drops key, so the next get reads again: the run's published
// revision is about to change.
func (c *liveCache[T]) forget(key string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	delete(c.entries, key)
}
