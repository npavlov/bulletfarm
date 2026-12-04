package auth

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base32"
	"encoding/base64"
	"net/http"
	"strings"
	"sync"
	"time"
)

const ExchangePath = "/api/v1/pairings/exchange"

// Exchange admits only the public operation that verifies an invitation.
type Exchange struct{}

func (Exchange) Authorize(r *http.Request) (Identity, error) {
	if r.Method == http.MethodPost && r.URL.Path == ExchangePath ||
		r.URL.Path == "/pair" && (r.Method == http.MethodGet || r.Method == http.MethodPost) {
		return Identity{Kind: "pairing"}, nil
	}
	return Identity{}, ErrNotAuthorized
}

type Registrar interface {
	RegisterDevice(ctx context.Context, id, name string, digest []byte, paired time.Time) error
}

// Pairings holds the city's current, short-lived invitation. A service restart
// discards the invitation. Paired devices live in the database.
type Pairings struct {
	Devices  Registrar
	mu       sync.Mutex
	codeHash [sha256.Size]byte
	expires  time.Time
}

func (p *Pairings) Issue() (string, time.Time) {
	p.mu.Lock()
	defer p.mu.Unlock()
	var raw [10]byte
	rand.Read(raw[:])
	code := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(raw[:])
	p.codeHash = sha256.Sum256([]byte(code))
	p.expires = time.Now().UTC().Add(5 * time.Minute)
	return code, p.expires
}

// Redeem serializes verification, registration and consumption. If a store
// write fails, the device can retry with the original invitation.
func (p *Pairings) Redeem(ctx context.Context, code, name string) (string, error) {
	code = strings.ToUpper(strings.ReplaceAll(strings.TrimSpace(code), "-", ""))
	hash := sha256.Sum256([]byte(code))
	p.mu.Lock()
	defer p.mu.Unlock()
	now := time.Now().UTC()
	if !now.Before(p.expires) || subtle.ConstantTimeCompare(hash[:], p.codeHash[:]) != 1 {
		return "", ErrNotAuthorized
	}
	var raw [32]byte
	rand.Read(raw[:])
	token := base64.RawURLEncoding.EncodeToString(raw[:])
	digest := sha256.Sum256([]byte(token))
	if err := p.Devices.RegisterDevice(ctx, rand.Text(), name, digest[:], now); err != nil {
		return "", err
	}
	p.expires = time.Time{}
	p.codeHash = [sha256.Size]byte{}
	return token, nil
}
