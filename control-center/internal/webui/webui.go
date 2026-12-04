// Package webui serves the web UI: the production build embedded in the
// binary, or — in dev mode — a proxy to the Vite dev server.
//
// The embed directive cannot reach outside its package directory, so `make build`
// copies control-center/web/dist into internal/webui/dist before compiling.
// When no build was copied, a placeholder page explains how to make one;
// the API keeps working either way.
package webui

import (
	"embed"
	"fmt"
	"io/fs"
	"log/slog"
	"net/http"
	"net/http/httputil"
	"net/url"
	"path"
	"strings"
)

//go:embed all:dist
var embedded embed.FS

// Dist returns the embedded web build (rooted at dist/).
func Dist() fs.FS {
	sub, err := fs.Sub(embedded, "dist")
	if err != nil {
		panic(err) // the directory is part of the source tree
	}
	return sub
}

// Static serves a single-page application from fsys: existing files as
// they are, any other path without a file extension as index.html so
// client-side routes survive a reload. Without index.html it serves a
// placeholder page.
func Static(fsys fs.FS) http.Handler {
	_, err := fs.Stat(fsys, "index.html")
	hasIndex := err == nil
	files := http.FileServerFS(fsys)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if !hasIndex {
			placeholder(w)
			return
		}
		name := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
		if name != "" && name != "index.html" {
			if st, err := fs.Stat(fsys, name); err == nil && !st.IsDir() {
				if strings.HasPrefix(name, "assets/") {
					// Vite fingerprints everything under assets/.
					w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
				}
				files.ServeHTTP(w, r)
				return
			}
			if path.Ext(name) != "" {
				http.NotFound(w, r)
				return
			}
		}
		w.Header().Set("Cache-Control", "no-cache")
		http.ServeFileFS(w, r, fsys, "index.html")
	})
}

func placeholder(w http.ResponseWriter) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	_, _ = fmt.Fprint(w, placeholderHTML)
}

const placeholderHTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Bullet Farm</title>
</head>
<body>
<h1>Bullet Farm control center</h1>
<p>The service is running, but this binary was built without the web UI.</p>
<p>Build it with <code>make build</code> in <code>control-center/</code> after
<code>control-center/web</code> has been built, or start <code>make dev</code>
to work against the Vite dev server.</p>
<p>The API is available at <a href="/api/v1/health">/api/v1/health</a>.</p>
</body>
</html>
`

// DevProxy forwards every request to the Vite dev server at target
// (e.g. http://127.0.0.1:5173), including the hot-reload WebSocket.
func DevProxy(target string, log *slog.Logger) (http.Handler, error) {
	u, err := url.Parse(target)
	if err != nil || u.Scheme == "" || u.Host == "" {
		return nil, fmt.Errorf("webui: invalid dev server URL %q", target)
	}
	if log == nil {
		log = slog.Default()
	}
	p := httputil.NewSingleHostReverseProxy(u)
	p.ErrorHandler = func(w http.ResponseWriter, r *http.Request, err error) {
		log.Warn("dev server unreachable", "target", target, "err", err)
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.WriteHeader(http.StatusBadGateway)
		_, _ = fmt.Fprintf(w, "The Vite dev server at %s is not answering. Start it in control-center/web, or run without -dev.\n", target)
	}
	return p, nil
}
