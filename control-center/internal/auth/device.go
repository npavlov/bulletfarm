package auth

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"net/http"
	"strings"
)

const DeviceCookie = "bulletfarm_device"

// DeviceStore resolves an active token digest and records its last use.
// An unknown or revoked digest returns an empty id.
type DeviceStore interface {
	UseDevice(context.Context, []byte) (string, error)
}

type Device struct{ Store DeviceStore }

func (a Device) Authorize(r *http.Request) (Identity, error) {
	hash, ok := deviceDigest(r)
	if !ok {
		return Identity{}, ErrNotAuthorized
	}
	id, err := a.Store.UseDevice(r.Context(), hash[:])
	if err != nil {
		return Identity{}, err
	}
	if id == "" {
		return Identity{}, ErrNotAuthorized
	}
	return Identity{Principal: AdminPrincipal, Kind: "device", Subject: id}, nil
}

func deviceDigest(r *http.Request) ([sha256.Size]byte, bool) {
	var token string
	if values := r.Header.Values("Authorization"); len(values) > 0 {
		if len(values) != 1 {
			return [sha256.Size]byte{}, false
		}
		scheme, value, ok := strings.Cut(values[0], " ")
		if !ok || !strings.EqualFold(scheme, "Bearer") {
			return [sha256.Size]byte{}, false
		}
		token = value
	} else if cookies := r.CookiesNamed(DeviceCookie); len(cookies) == 1 {
		token = cookies[0].Value
	}
	// Issued tokens are 32 random bytes encoded as unpadded base64url.
	if len(token) != base64.RawURLEncoding.EncodedLen(32) {
		return [sha256.Size]byte{}, false
	}
	if _, err := base64.RawURLEncoding.Strict().DecodeString(token); err != nil {
		return [sha256.Size]byte{}, false
	}
	return sha256.Sum256([]byte(token)), true
}
