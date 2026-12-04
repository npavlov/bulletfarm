package auth

import (
	"context"
	"crypto/sha256"
	"net/http"
	"sync"
)

// Sessions cancels requests, including live event streams, as soon as their
// device is revoked. The database remains the authority on new requests.
type Sessions struct {
	mu     sync.Mutex
	next   uint64
	active map[[sha256.Size]byte]map[uint64]context.CancelFunc
}

func (s *Sessions) Track(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hash, ok := deviceDigest(r)
		if !ok || isLoopbackPeer(r.RemoteAddr) {
			next.ServeHTTP(w, r)
			return
		}
		// Register before the database lookup. A request racing revocation
		// either observes the revoked row or is already here for End to cancel.
		ctx, cancel := context.WithCancel(r.Context())
		s.mu.Lock()
		if s.active == nil {
			s.active = make(map[[sha256.Size]byte]map[uint64]context.CancelFunc)
		}
		if s.active[hash] == nil {
			s.active[hash] = make(map[uint64]context.CancelFunc)
		}
		id := s.next
		s.next++
		s.active[hash][id] = cancel
		s.mu.Unlock()
		defer func() {
			cancel()
			s.mu.Lock()
			delete(s.active[hash], id)
			if len(s.active[hash]) == 0 {
				delete(s.active, hash)
			}
			s.mu.Unlock()
		}()
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

func (s *Sessions) End(hash []byte) {
	if len(hash) != sha256.Size {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, cancel := range s.active[[sha256.Size]byte(hash)] {
		cancel()
	}
}
