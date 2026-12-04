package webui

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func get(t *testing.T, h http.Handler, path string) *httptest.ResponseRecorder {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	return rec
}

func TestPlaceholderWithoutBuild(t *testing.T) {
	h := Static(fstest.MapFS{".gitkeep": {}})
	for _, p := range []string{"/", "/runs/abc", "/assets/app.js"} {
		rec := get(t, h, p)
		if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "built without the web UI") {
			t.Fatalf("%s: %d %q", p, rec.Code, rec.Body.String())
		}
	}
}

func TestEmbeddedDistServes(t *testing.T) {
	// Whatever was copied in (or only .gitkeep), the handler must answer /.
	rec := get(t, Static(Dist()), "/")
	if rec.Code != http.StatusOK {
		t.Fatalf("code %d", rec.Code)
	}
}

func TestSPA(t *testing.T) {
	fsys := fstest.MapFS{
		"index.html":         {Data: []byte("<html>app</html>")},
		"assets/app-1a2b.js": {Data: []byte("console.log(1)")},
		"favicon.svg":        {Data: []byte("<svg/>")},
	}
	h := Static(fsys)

	rec := get(t, h, "/")
	if rec.Code != http.StatusOK || rec.Body.String() != "<html>app</html>" || rec.Header().Get("Cache-Control") != "no-cache" {
		t.Fatalf("index: %d %q %q", rec.Code, rec.Body.String(), rec.Header().Get("Cache-Control"))
	}
	rec = get(t, h, "/runs/bf-1/units")
	if rec.Code != http.StatusOK || rec.Body.String() != "<html>app</html>" {
		t.Fatalf("client route: %d %q", rec.Code, rec.Body.String())
	}
	rec = get(t, h, "/assets/app-1a2b.js")
	if rec.Code != http.StatusOK || !strings.Contains(rec.Header().Get("Cache-Control"), "immutable") {
		t.Fatalf("asset: %d %q", rec.Code, rec.Header().Get("Cache-Control"))
	}
	rec = get(t, h, "/favicon.svg")
	if rec.Code != http.StatusOK || rec.Body.String() != "<svg/>" {
		t.Fatalf("file: %d", rec.Code)
	}
	if rec = get(t, h, "/assets/missing.js"); rec.Code != http.StatusNotFound {
		t.Fatalf("missing asset: %d", rec.Code)
	}
	req := httptest.NewRequest(http.MethodPost, "/", nil)
	rr := httptest.NewRecorder()
	h.ServeHTTP(rr, req)
	if rr.Code != http.StatusMethodNotAllowed {
		t.Fatalf("POST: %d", rr.Code)
	}
}

func TestDevProxy(t *testing.T) {
	vite := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "vite:"+r.URL.Path)
	}))
	h, err := DevProxy(vite.URL, nil)
	if err != nil {
		t.Fatal(err)
	}
	if rec := get(t, h, "/src/main.tsx"); rec.Body.String() != "vite:/src/main.tsx" {
		t.Fatalf("proxied %q", rec.Body.String())
	}
	vite.Close()
	if rec := get(t, h, "/"); rec.Code != http.StatusBadGateway {
		t.Fatalf("down: %d", rec.Code)
	}
	if _, err := DevProxy("not a url", nil); err == nil {
		t.Fatal("bad URL accepted")
	}
}
