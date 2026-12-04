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
	var token string
	if values := r.Header.Values("Authorization"); len(values) > 0 {
		if len(values) != 1 {
			return Identity{}, ErrNotAuthorized
		}
		scheme, value, ok := strings.Cut(values[0], " ")
		if !ok || !strings.EqualFold(scheme, "Bearer") {
			return Identity{}, ErrNotAuthorized
		}
		token = value
	} else if cookies := r.CookiesNamed(DeviceCookie); len(cookies) == 1 {
		token = cookies[0].Value
	}
	// Issued tokens are 32 random bytes encoded as unpadded base64url.
	if len(token) != base64.RawURLEncoding.EncodedLen(32) {
		return Identity{}, ErrNotAuthorized
	}
	if _, err := base64.RawURLEncoding.Strict().DecodeString(token); err != nil {
		return Identity{}, ErrNotAuthorized
	}
	hash := sha256.Sum256([]byte(token))
	id, err := a.Store.UseDevice(r.Context(), hash[:])
	if err != nil {
		return Identity{}, err
	}
	if id == "" {
		return Identity{}, ErrNotAuthorized
	}
	return Identity{Kind: "device", Subject: id}, nil
}
