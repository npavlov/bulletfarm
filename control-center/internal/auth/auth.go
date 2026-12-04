// Package auth decides who may use the control center.
//
// The rule: requests from the same machine need no authentication; requests
// from any other device need a device token obtained by pairing. The
// serving process checks paired-device credentials after the loopback check.
//
// The seam for pairing is the Authorizer interface: a device-token
// authorizer is chained after Loopback and returns an Identity for a valid
// token. Handlers read the caller from the request context, never from the
// network address, so adding users later changes no handler.
package auth

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
)

// AdminPrincipal is the single operator represented by both host and paired
// device credentials. The authentication method and device id stay separate.
const AdminPrincipal = "admin"

// Identity is who made a request.
type Identity struct {
	// Principal is the account receiving the grant. A public pairing exchange
	// carries no principal until the one-time code has been verified.
	Principal string
	// Kind is how the caller was recognised: "local" for loopback; later
	// "device" for a paired device.
	Kind string
	// Subject identifies the caller within Kind (the device id, later).
	Subject string
}

// ErrNotAuthorized is returned by an Authorizer that does not recognise
// the request; the next Authorizer in a chain is consulted.
var ErrNotAuthorized = errors.New("not authorized")

// Denied is returned to stop the chain with a specific reason.
type Denied struct {
	Code    string
	Message string
}

func (d *Denied) Error() string { return d.Message }

// Authorizer recognises a request or declines it.
type Authorizer interface {
	Authorize(r *http.Request) (Identity, error)
}

// Loopback accepts requests whose peer address is a loopback address and
// whose Host header names this machine. Checking Host defeats DNS
// rebinding: a hostile web page cannot reach the unauthenticated loopback
// API through a name that resolves to 127.0.0.1.
//
// Proxy headers (X-Forwarded-For, Forwarded) are deliberately ignored: a
// local reverse proxy would make every remote client look local, so
// running behind one is unsupported until device tokens exist.
type Loopback struct{}

// Authorize implements Authorizer.
func (Loopback) Authorize(r *http.Request) (Identity, error) {
	if !isLoopbackPeer(r.RemoteAddr) {
		return Identity{}, ErrNotAuthorized
	}
	if !isLocalHost(r.Host) {
		return Identity{}, &Denied{
			Code:    "host_not_allowed",
			Message: "The control center only answers to localhost, 127.0.0.1 or [::1] on this machine.",
		}
	}
	return Identity{Principal: AdminPrincipal, Kind: "local"}, nil
}

func isLoopbackPeer(remoteAddr string) bool {
	host, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		host = remoteAddr
	}
	addr, err := netip.ParseAddr(strings.Trim(host, "[]"))
	if err != nil {
		return false
	}
	return addr.Unmap().IsLoopback()
}

func isLocalHost(hostport string) bool {
	if hostport == "" {
		return true // HTTP/1.0 without Host; the peer is already loopback
	}
	host, _, err := net.SplitHostPort(hostport)
	if err != nil {
		host = hostport
	}
	host = strings.TrimSuffix(strings.ToLower(strings.Trim(host, "[]")), ".")
	if host == "localhost" || strings.HasSuffix(host, ".localhost") {
		return true
	}
	addr, err := netip.ParseAddr(host)
	return err == nil && addr.Unmap().IsLoopback()
}

type ctxKey struct{}

// FromContext returns the identity the middleware attached.
func FromContext(ctx context.Context) (Identity, bool) {
	id, ok := ctx.Value(ctxKey{}).(Identity)
	return id, ok
}

// WithIdentity returns ctx carrying id (for tests and internal callers).
func WithIdentity(ctx context.Context, id Identity) context.Context {
	return context.WithValue(ctx, ctxKey{}, id)
}

// Middleware admits a request when any Authorizer recognises it and
// refuses it with 403 otherwise.
func Middleware(log *slog.Logger, authorizers ...Authorizer) func(http.Handler) http.Handler {
	if log == nil {
		log = slog.Default()
	}
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if !sameOrigin(r) {
				forbid(w, r, log, "origin_not_allowed", "The browser origin must match the control center.")
				return
			}
			for _, a := range authorizers {
				id, err := a.Authorize(r)
				if err == nil {
					if id.Kind == "device" {
						w.Header().Set("Cache-Control", "private, no-store")
					}
					next.ServeHTTP(w, r.WithContext(WithIdentity(r.Context(), id)))
					return
				}
				var denied *Denied
				if errors.As(err, &denied) {
					forbid(w, r, log, denied.Code, denied.Message)
					return
				}
				if !errors.Is(err, ErrNotAuthorized) {
					log.Error("could not check request credentials", "err", err)
					http.Error(w, "Could not verify request credentials.", http.StatusServiceUnavailable)
					return
				}
			}
			forbid(w, r, log, "device_token_required", "Pair this device to access the control center.")
		})
	}
}

func forbid(w http.ResponseWriter, r *http.Request, log *slog.Logger, code, msg string) {
	log.Warn("request refused", "code", code, "remote", r.RemoteAddr, "host", r.Host, "path", r.URL.Path)
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusForbidden)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": code, "message": msg})
}

// Native clients may omit Origin. Browsers that send it must name this exact
// scheme and authority, including for read-only endpoints and event streams.
func sameOrigin(r *http.Request) bool {
	values := r.Header.Values("Origin")
	if len(values) == 0 {
		return true
	}
	if len(values) != 1 {
		return false
	}
	origin, err := url.Parse(values[0])
	scheme := "http"
	if r.TLS != nil {
		scheme = "https"
	}
	return err == nil && origin.Scheme == scheme && strings.EqualFold(origin.Host, r.Host) &&
		origin.Host != "" && origin.User == nil && origin.Path == "" && origin.RawQuery == "" && origin.Fragment == ""
}
