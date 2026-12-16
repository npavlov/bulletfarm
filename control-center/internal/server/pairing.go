package server

import (
	"context"
	"errors"
	"net"
	"net/http"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
)

type securePairingKey struct{}

// pairingAgentKey carries the exchange request's User-Agent.
type pairingAgentKey struct{}

func pairingTransport(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == auth.ExchangePath && r.Method == http.MethodPost {
			r.Body = http.MaxBytesReader(w, r.Body, 4096)
		}
		if r.URL.Path == auth.ExchangePath || r.URL.Path == "/api/v1/pairings" || r.URL.Path == "/mcp" {
			w.Header().Set("Cache-Control", "no-store")
			ctx := context.WithValue(r.Context(), securePairingKey{}, r.TLS != nil)
			r = r.WithContext(context.WithValue(ctx, pairingAgentKey{}, r.UserAgent()))
		}
		next.ServeHTTP(w, r)
	})
}

func (a *api) CreatePairing(ctx context.Context, _ apigen.CreatePairingRequestObject) (apigen.CreatePairingResponseObject, error) {
	if a.pairings == nil || a.network.ListenIsLoopback() {
		return apigen.CreatePairing409JSONResponse{Error: "lan_disabled", Message: "Enable LAN access and restart the control center before pairing a device."}, nil
	}
	code, expiry := a.pairings.Issue()
	scheme := "http"
	if secure, _ := ctx.Value(securePairingKey{}).(bool); secure {
		scheme = "https"
	}
	listen := a.network.Listen
	if host, port, err := net.SplitHostPort(listen); err == nil && port == "0" {
		if addr, ok := ctx.Value(http.LocalAddrContextKey).(net.Addr); ok {
			_, actual, err := net.SplitHostPort(addr.String())
			if err == nil {
				listen = net.JoinHostPort(host, actual)
			}
		}
	}
	link, err := pairingURL(listen, scheme, code)
	if err != nil {
		return nil, err
	}
	modules, err := qrModules(link)
	if err != nil {
		return nil, err
	}
	return apigen.CreatePairing201JSONResponse{Code: code, ExpiresAt: expiry, Link: link, Modules: modules}, nil
}

func (a *api) ExchangePairing(ctx context.Context, req apigen.ExchangePairingRequestObject) (apigen.ExchangePairingResponseObject, error) {
	if req.Body == nil || req.Body.Code == "" {
		return apigen.ExchangePairing400JSONResponse{Error: "missing_code", Message: "Enter the pairing code."}, nil
	}
	name := strings.TrimSpace(req.Body.Name)
	if name == "" {
		agent, _ := ctx.Value(pairingAgentKey{}).(string)
		name = a.derivedDeviceName(ctx, agent)
	}
	if utf8.RuneCountInString(name) > 100 || strings.ContainsFunc(name, unicode.IsControl) {
		return apigen.ExchangePairing400JSONResponse{Error: "invalid_name", Message: "Use a device name of up to 100 printable characters."}, nil
	}
	secure, _ := ctx.Value(securePairingKey{}).(bool)
	c, err := a.redeemCookie(ctx, req.Body.Code, name, secure)
	if errors.Is(err, auth.ErrNotAuthorized) {
		return apigen.ExchangePairing403JSONResponse{Error: "invalid_invitation", Message: "This invitation is invalid or has expired. Request a new pairing code."}, nil
	}
	if err != nil {
		return nil, err
	}
	return apigen.ExchangePairing204Response{Headers: apigen.ExchangePairing204ResponseHeaders{SetCookie: c.String()}}, nil
}

func (a *api) redeemCookie(ctx context.Context, code, name string, secure bool) (*http.Cookie, error) {
	if a.pairings == nil || a.network.ListenIsLoopback() {
		return nil, auth.ErrNotAuthorized
	}
	token, err := a.pairings.Redeem(ctx, code, name)
	if err != nil {
		return nil, err
	}
	return &http.Cookie{Name: auth.DeviceCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, Secure: secure, MaxAge: 365 * 24 * 60 * 60}, nil
}
