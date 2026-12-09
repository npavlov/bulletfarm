package server

import (
	"context"
	"sync"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

const (
	// rigListTTL is how long a rig listing is served without asking gc
	// again. `gc rig list` can take seconds in a city with many stores, and
	// the panel's own rig changes clear the cache at once.
	rigListTTL = 30 * time.Second
	// rigListReadTimeout bounds one background `gc bulletfarm rig list`. It
	// does not follow the request that started it, so a slow city still
	// fills the cache for the next request.
	rigListReadTimeout = time.Minute
	// contextNameWait is how long the shell's context read waits for a rig
	// listing it does not have yet before answering without gc's city name.
	contextNameWait = 300 * time.Millisecond
)

// rigListCache keeps the last rig listing and runs at most one read at a
// time, so the shell's context read and Settings › Rigs share one gc call
// instead of each starting their own.
type rigListCache struct {
	read func(context.Context) (livestate.RigListing, error)
	now  func() time.Time
	ttl  time.Duration

	mu       sync.Mutex
	listing  livestate.RigListing
	readAt   time.Time
	have     bool
	cityName string       // gc's city name, kept: it does not change while the service runs
	inflight *rigListRead // the read in progress, if any
	gen      int          // bumped by invalidate: a read started before it is not cached
}

// rigListRead is one gc read; its result is valid once done is closed.
type rigListRead struct {
	done    chan struct{}
	listing livestate.RigListing
	err     error
}

func newRigListCache(read func(context.Context) (livestate.RigListing, error)) *rigListCache {
	return &rigListCache{read: read, now: time.Now, ttl: rigListTTL}
}

// start begins a background read unless one is running, and returns it.
// Callers hold c.mu.
func (c *rigListCache) start() *rigListRead {
	if c.inflight != nil {
		return c.inflight
	}
	r := &rigListRead{done: make(chan struct{})}
	c.inflight = r
	gen := c.gen
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), rigListReadTimeout)
		listing, err := c.read(ctx)
		cancel()
		c.mu.Lock()
		r.listing, r.err = listing, err
		if err == nil && listing.CityName != "" {
			c.cityName = listing.CityName
		}
		if err == nil && gen == c.gen {
			c.listing, c.readAt, c.have = listing, c.now(), true
		}
		if c.inflight == r {
			c.inflight = nil
		}
		c.mu.Unlock()
		close(r.done)
	}()
	return r
}

// get returns a listing no older than the TTL, reading it from gc (or
// joining a read in progress) when there is none. The read outlives a
// request that gives up, so the next request finds it.
func (c *rigListCache) get(ctx context.Context) (livestate.RigListing, error) {
	c.mu.Lock()
	if c.have && c.now().Sub(c.readAt) < c.ttl {
		listing := c.listing
		c.mu.Unlock()
		return listing, nil
	}
	r := c.start()
	c.mu.Unlock()
	select {
	case <-r.done:
	case <-ctx.Done():
		return livestate.RigListing{}, ctx.Err()
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return r.listing, r.err
}

// name returns gc's city name, or "" when it is not known yet. It never
// waits on gc for longer than wait: an unknown name starts a background read
// and the caller answers without it.
func (c *rigListCache) name(ctx context.Context, wait time.Duration) string {
	c.mu.Lock()
	if c.cityName != "" {
		name := c.cityName
		c.mu.Unlock()
		return name
	}
	r := c.start()
	c.mu.Unlock()
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case <-r.done:
	case <-timer.C:
	case <-ctx.Done():
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.cityName
}

// invalidate drops the cached listing after the panel adds or removes a
// rig, and detaches a read already running so the next request reads again;
// the city name stays.
func (c *rigListCache) invalidate() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.have = false
	c.gen++
	c.inflight = nil
}
