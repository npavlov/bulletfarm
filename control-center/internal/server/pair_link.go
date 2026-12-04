package server

import (
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"

	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"rsc.io/qr"
)

// Advertise a concrete LAN interface for a wildcard listener. Prefer a
// private IPv4 address; an explicit listen host disambiguates multiple LANs.
func pairingURL(listen, scheme, code string) (string, error) {
	host, port, err := net.SplitHostPort(listen)
	if err != nil {
		return "", err
	}
	if ip, err := netip.ParseAddr(host); host == "" || err == nil && ip.IsUnspecified() {
		addrs, err := net.InterfaceAddrs()
		if err != nil {
			return "", err
		}
		var fallback net.IP
		for _, a := range addrs {
			n, ok := a.(*net.IPNet)
			if !ok || !n.IP.IsGlobalUnicast() {
				continue
			}
			if n.IP.To4() != nil && n.IP.IsPrivate() {
				fallback = n.IP
				break
			}
			if fallback == nil {
				fallback = n.IP
			}
		}
		if fallback == nil {
			return "", errors.New("no LAN address available for pairing")
		}
		host = fallback.String()
	}
	link := url.URL{Scheme: scheme, Host: net.JoinHostPort(host, port), Path: "/pair", Fragment: code}
	return link.String(), nil
}

func qrModules(link string) ([][]bool, error) {
	code, err := qr.Encode(link, qr.M)
	if err != nil {
		return nil, err
	}
	matrix := make([][]bool, code.Size)
	for y := range matrix {
		matrix[y] = make([]bool, code.Size)
		for x := range matrix[y] {
			matrix[y][x] = code.Black(x, y)
		}
	}
	return matrix, nil
}

// Opening the link submits the fragment in a POST body. The code stays out of
// request URLs, access logs and referrers. The exchange returns the UI or a
// standard HTTP error, so this page needs no public UI assets.
const pairLanding = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Pair with Bullet Farm</title></head>
<body><form method="post" action="/pair"><input type="hidden" name="code"></form>
<script>document.forms[0].elements.code.value = location.hash.slice(1);
history.replaceState(null, "", "/pair");
document.forms[0].submit();</script></body></html>`

func (a *api) browserPairing(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "same-origin")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
	if r.Method == http.MethodGet {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write([]byte(pairLanding))
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	if err := r.ParseForm(); err != nil {
		writeError(w, 400, "bad_request", "Could not read the pairing code.")
		return
	}
	c, err := a.redeemCookie(r.Context(), r.PostForm.Get("code"), "Paired device", r.TLS != nil)
	if errors.Is(err, auth.ErrNotAuthorized) {
		writeError(w, 403, "invalid_invitation", "Open a new pairing link from the control center.")
		return
	}
	if err != nil {
		writeError(w, 500, "pairing_failed", "Could not register the device. Try again.")
		return
	}
	http.SetCookie(w, c)
	http.Redirect(w, r, "/", http.StatusSeeOther)
}
