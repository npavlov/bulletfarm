package server

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type terminalSource struct {
	livestate.Source
	mu     sync.Mutex
	opened []string
	err    error
}

func (s *terminalSource) PrepareTerminal(_ context.Context, run, open string) (livestate.TerminalTarget, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.opened = append(s.opened, run+":"+open)
	if s.err != nil {
		return livestate.TerminalTarget{}, s.err
	}
	return livestate.TerminalTarget{Run: run, Session: "bulletfarm-" + run + "-0123456789ab", Worktree: "/work/" + run,
		Tmux: "/usr/bin/tmux", Attached: 1, Opened: open, Program: map[string]string{"ide": "code"}[open]}, nil
}

// echoProcess stands in for an attached tmux client: it echoes input.
type echoProcess struct {
	input   chan []byte
	resized chan [2]uint16
	closed  chan struct{}
	once    sync.Once
}

func newEchoProcess() *echoProcess {
	return &echoProcess{input: make(chan []byte, 16), resized: make(chan [2]uint16, 16), closed: make(chan struct{})}
}

func (p *echoProcess) Read(b []byte) (int, error) {
	select {
	case data := <-p.input:
		return copy(b, data), nil
	case <-p.closed:
		return 0, io.EOF
	}
}

func (p *echoProcess) Write(b []byte) (int, error) {
	select {
	case p.input <- bytes.Clone(b):
		return len(b), nil
	case <-p.closed:
		return 0, io.ErrClosedPipe
	}
}

func (p *echoProcess) Resize(cols, rows uint16) error {
	p.resized <- [2]uint16{cols, rows}
	return nil
}

func (p *echoProcess) Close() error {
	p.once.Do(func() { close(p.closed) })
	return nil
}

type terminalHarness struct {
	srv       *httptest.Server
	source    *terminalSource
	processes chan *echoProcess
	targets   chan livestate.TerminalTarget
}

func newTerminalHarness(t *testing.T) *terminalHarness {
	t.Helper()
	h := &terminalHarness{source: &terminalSource{}, processes: make(chan *echoProcess, 8), targets: make(chan livestate.TerminalTarget, 8)}
	h.srv = httptest.NewServer(Handler(Options{
		Source: h.source,
		Terminal: func(_ context.Context, target livestate.TerminalTarget, _, _ uint16) (TerminalProcess, error) {
			p := newEchoProcess()
			h.targets <- target
			h.processes <- p
			return p, nil
		},
	}))
	t.Cleanup(h.srv.Close)
	return h
}

func (h *terminalHarness) post(t *testing.T, path, origin, body string) (*http.Response, []byte) {
	t.Helper()
	req, _ := http.NewRequest("POST", h.srv.URL+path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	data, _ := io.ReadAll(res.Body)
	return res, data
}

func (h *terminalHarness) token(t *testing.T, run string) string {
	t.Helper()
	res, body := h.post(t, "/api/v1/runs/"+run+"/terminal/session", h.srv.URL, "")
	var session apigen.RunTerminalSession
	if res.StatusCode != 200 || json.Unmarshal(body, &session) != nil || session.Token == "" {
		t.Fatalf("session: %d %s", res.StatusCode, body)
	}
	if session.Session != "bulletfarm-"+run+"-0123456789ab" || session.AttachCommand != "tmux attach -t ="+session.Session || session.AttachedClients != 1 {
		t.Fatalf("session state: %+v", session)
	}
	return session.Token
}

func (h *terminalHarness) dial(ctx context.Context, run, token, origin string) (*websocket.Conn, *http.Response, error) {
	header := http.Header{}
	if origin != "" {
		header.Set("Origin", origin)
	}
	url := "ws" + strings.TrimPrefix(h.srv.URL, "http") + "/api/v1/runs/" + run + "/terminal/stream?token=" + token
	return websocket.Dial(ctx, url, &websocket.DialOptions{HTTPHeader: header})
}

func TestBrowserTerminalRelaysTheSessionToTheLocalPanel(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	h := newTerminalHarness(t)
	token := h.token(t, "demo-1")
	conn, _, err := h.dial(ctx, "demo-1", token, h.srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	if target := <-h.targets; target.Session != "bulletfarm-demo-1-0123456789ab" {
		t.Fatalf("attached to %+v", target)
	}
	proc := <-h.processes

	if err := conn.Write(ctx, websocket.MessageBinary, []byte("ls\r")); err != nil {
		t.Fatal(err)
	}
	kind, data, err := conn.Read(ctx)
	if err != nil || kind != websocket.MessageBinary || string(data) != "ls\r" {
		t.Fatalf("echo: %v %q %v", kind, data, err)
	}
	for _, msg := range []string{`{"type":"resize","cols":120,"rows":40}`, `{"type":"resize","cols":99999,"rows":-3}`} {
		if err := conn.Write(ctx, websocket.MessageText, []byte(msg)); err != nil {
			t.Fatal(err)
		}
	}
	if got := <-proc.resized; got != [2]uint16{120, 40} {
		t.Fatalf("resize: %v", got)
	}
	if got := <-proc.resized; got != [2]uint16{terminalMaxSize, 1} {
		t.Fatalf("clamped resize: %v", got)
	}

	// Closing the tab ends the attached client only.
	_ = conn.Close(websocket.StatusNormalClosure, "")
	select {
	case <-proc.closed:
	case <-ctx.Done():
		t.Fatal("the attached client survived the disconnect")
	}

	// The token was single use.
	if _, res, err := h.dial(ctx, "demo-1", token, h.srv.URL); err == nil || res == nil || res.StatusCode != http.StatusForbidden {
		t.Fatalf("reused token: %v %v", res, err)
	}
}

func TestBrowserTerminalRefusesForeignOriginsAndTokens(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	h := newTerminalHarness(t)
	for _, tc := range []struct {
		name, run, origin string
		token             func() string
	}{
		{"cross-origin page", "demo-1", "http://attacker.example", func() string { return h.token(t, "demo-1") }},
		{"no origin", "demo-1", "", func() string { return h.token(t, "demo-1") }},
		{"another run's token", "demo-2", h.srv.URL, func() string { return h.token(t, "demo-1") }},
		{"no token", "demo-1", h.srv.URL, func() string { return "" }},
		{"invented token", "demo-1", h.srv.URL, func() string { return "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" }},
	} {
		_, res, err := h.dial(ctx, tc.run, tc.token(), tc.origin)
		if err == nil || res == nil || res.StatusCode != http.StatusForbidden {
			t.Fatalf("%s: %v %v", tc.name, res, err)
		}
	}
	select {
	case <-h.processes:
		t.Fatal("a refused upgrade attached a client")
	default:
	}

	// A page on another origin cannot even ask for a token.
	if res, body := h.post(t, "/api/v1/runs/demo-1/terminal/session", "http://attacker.example", ""); res.StatusCode != http.StatusForbidden {
		t.Fatalf("cross-origin token: %d %s", res.StatusCode, body)
	}
}

func TestBrowserTerminalBoundsMessages(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	h := newTerminalHarness(t)
	conn, _, err := h.dial(ctx, "demo-1", h.token(t, "demo-1"), h.srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	proc := <-h.processes
	_ = conn.Write(ctx, websocket.MessageBinary, make([]byte, terminalMessageLimit+1))
	if _, _, err := conn.Read(ctx); websocket.CloseStatus(err) != websocket.StatusMessageTooBig {
		t.Fatalf("oversized message: %v", err)
	}
	select {
	case <-proc.closed:
	case <-ctx.Done():
		t.Fatal("the attached client survived an oversized message")
	}
}

func TestTerminalGrantsAreOneTimeShortLivedAndPerRun(t *testing.T) {
	now := time.Unix(1000, 0)
	g := &terminalGrants{now: func() time.Time { return now }}
	target := livestate.TerminalTarget{Run: "demo-1", Session: "bulletfarm-demo-1-0123456789ab"}
	token, expires, err := g.issue(target)
	if err != nil || len(token) < 40 || !expires.Equal(now.Add(terminalGrantTTL)) {
		t.Fatalf("issue: %q %v %v", token, expires, err)
	}
	if _, ok := g.redeem(token, "demo-2"); ok {
		t.Fatal("redeemed for another run")
	}
	if _, ok := g.redeem(token, "demo-1"); ok {
		t.Fatal("a token presented for the wrong run stays usable")
	}
	token, _, _ = g.issue(target)
	now = now.Add(terminalGrantTTL)
	if _, ok := g.redeem(token, "demo-1"); ok {
		t.Fatal("redeemed an expired token")
	}
	token, _, _ = g.issue(target)
	if got, ok := g.redeem(token, "demo-1"); !ok || got != target {
		t.Fatalf("redeem: %+v %v", got, ok)
	}
	if _, ok := g.redeem(token, "demo-1"); ok {
		t.Fatal("redeemed twice")
	}
	for range terminalGrantLimit {
		if _, _, err := g.issue(target); err != nil {
			t.Fatal(err)
		}
	}
	if _, _, err := g.issue(target); err != errTooManyTerminalGrants {
		t.Fatalf("unbounded grants: %v", err)
	}
	now = now.Add(terminalGrantTTL)
	if _, _, err := g.issue(target); err != nil {
		t.Fatalf("expired grants are not pruned: %v", err)
	}
}

func TestTerminalHandlersServeOnlyTheLocalIdentity(t *testing.T) {
	s := &terminalSource{}
	a := &api{source: s, terminals: &terminalGrants{}}
	paired := auth.WithIdentity(context.Background(), auth.Identity{Principal: auth.AdminPrincipal, Kind: "device", Subject: "phone"})
	for _, ctx := range []context.Context{context.Background(), paired} {
		if res, err := a.CreateRunTerminalSession(ctx, apigen.CreateRunTerminalSessionRequestObject{RunId: "demo-1"}); err != nil {
			t.Fatal(err)
		} else if _, ok := res.(apigen.CreateRunTerminalSession403JSONResponse); !ok {
			t.Fatalf("session for a nonlocal caller: %T", res)
		}
		body := &apigen.RunTerminalLaunch{Open: apigen.RunTerminalLaunchOpenShell}
		if res, err := a.LaunchRunTerminal(ctx, apigen.LaunchRunTerminalRequestObject{RunId: "demo-1", Body: body}); err != nil {
			t.Fatal(err)
		} else if _, ok := res.(apigen.LaunchRunTerminal403JSONResponse); !ok {
			t.Fatalf("launch for a nonlocal caller: %T", res)
		}
	}
	if len(s.opened) != 0 {
		t.Fatalf("nonlocal callers reached the pack: %v", s.opened)
	}

	// A paired device whose request arrives on loopback (a local proxy) is
	// still refused by the stream itself.
	token, _, _ := a.terminals.issue(livestate.TerminalTarget{Run: "demo-1"})
	r := httptest.NewRequest("GET", "/api/v1/runs/demo-1/terminal/stream?token="+token, nil)
	r.RemoteAddr, r.Host = "127.0.0.1:4000", "127.0.0.1:7788"
	r.Header.Set("Origin", "http://127.0.0.1:7788")
	r.SetPathValue("runId", "demo-1")
	w := httptest.NewRecorder()
	a.streamRunTerminal(slog.Default()).ServeHTTP(w, r.WithContext(paired))
	if w.Code != http.StatusForbidden {
		t.Fatalf("paired stream: %d", w.Code)
	}
}

func TestTerminalLauncherAndRefusals(t *testing.T) {
	h := newTerminalHarness(t)
	res, body := h.post(t, "/api/v1/runs/demo-1/terminal/launch", h.srv.URL, `{"open":"claude"}`)
	var launched apigen.RunTerminalLaunched
	if res.StatusCode != 200 || json.Unmarshal(body, &launched) != nil || launched.Open != "claude" || launched.Session == "" {
		t.Fatalf("launch: %d %s", res.StatusCode, body)
	}
	res, body = h.post(t, "/api/v1/runs/demo-1/terminal/launch", h.srv.URL, `{"open":"ide"}`)
	if res.StatusCode != 200 || !strings.Contains(string(body), `"program":"code"`) {
		t.Fatalf("ide: %d %s", res.StatusCode, body)
	}
	if res, body = h.post(t, "/api/v1/runs/demo-1/terminal/launch", h.srv.URL, `{"open":"editor"}`); res.StatusCode == 200 {
		t.Fatalf("unknown launcher: %d %s", res.StatusCode, body)
	}
	if got := strings.Join(h.source.opened, ","); got != "demo-1:claude,demo-1:ide" {
		t.Fatalf("launchers asked for: %s", got)
	}
	h.source.err = &livestate.TerminalError{Code: "ide_missing", Message: "no desktop IDE found"}
	if res, body = h.post(t, "/api/v1/runs/demo-1/terminal/launch", h.srv.URL, `{"open":"ide"}`); res.StatusCode != 409 || !strings.Contains(string(body), "ide_missing") {
		t.Fatalf("missing IDE: %d %s", res.StatusCode, body)
	}
	h.source.err = &livestate.TerminalError{Code: "no_worktree", Message: "no assigned worktree for demo-1"}
	if res, body = h.post(t, "/api/v1/runs/demo-1/terminal/session", h.srv.URL, ""); res.StatusCode != 409 || !strings.Contains(string(body), "no_worktree") {
		t.Fatalf("no worktree: %d %s", res.StatusCode, body)
	}
}

func TestAttachCommandNamesOnlyAForeignSocket(t *testing.T) {
	t.Setenv("TMUX_TMPDIR", "")
	dir := "/tmp"
	if resolved, err := filepath.EvalSymlinks(dir); err == nil {
		dir = resolved
	}
	base := livestate.TerminalTarget{Session: "bulletfarm-demo-1-0123456789ab"}
	if got := attachCommand(base); got != "tmux attach -t =bulletfarm-demo-1-0123456789ab" {
		t.Fatal(got)
	}
	base.Socket = dir + "/tmux-" + strconv.Itoa(os.Getuid()) + "/default"
	if got := attachCommand(base); got != "tmux attach -t =bulletfarm-demo-1-0123456789ab" {
		t.Fatal(got)
	}
	base.Socket = "/var/run/it's/sock"
	if got := attachCommand(base); got != `tmux -S '/var/run/it'\''s/sock' attach -t =bulletfarm-demo-1-0123456789ab` {
		t.Fatal(got)
	}
}

// The real attacher, against a private tmux server: the client attaches,
// relays the pane, and detaches on Close while the session survives.
func TestAttachTmuxDetachesWithoutEndingTheSession(t *testing.T) {
	tmux, err := exec.LookPath("tmux")
	if err != nil || testing.Short() {
		t.Skip("tmux is not installed")
	}
	dir, err := os.MkdirTemp("/tmp", "bf-tmux-") // socket paths must stay short
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	socket := dir + "/s"
	session := "bulletfarm-demo-1-0123456789ab"
	run := func(args ...string) error {
		return exec.Command(tmux, append([]string{"-S", socket, "-f", "/dev/null"}, args...)...).Run()
	}
	if err := run("new-session", "-d", "-s", session, "-x", "80", "-y", "24", "cat"); err != nil {
		t.Skipf("tmux cannot start here: %v", err)
	}
	defer func() { _ = run("kill-server") }()

	proc, err := attachTmux(context.Background(), livestate.TerminalTarget{Session: session, Tmux: tmux, Socket: socket}, 100, 30)
	if err != nil {
		t.Fatal(err)
	}
	if err := proc.Resize(120, 40); err != nil {
		t.Fatal(err)
	}
	if _, err := proc.Write([]byte("bullet-farm-echo\r")); err != nil {
		t.Fatal(err)
	}
	seen := make(chan bool, 1)
	go func() {
		var out bytes.Buffer
		buf := make([]byte, 4096)
		for {
			n, err := proc.Read(buf)
			out.Write(buf[:n])
			if strings.Contains(out.String(), "bullet-farm-echo") {
				seen <- true
				return
			}
			if err != nil {
				seen <- false
				return
			}
		}
	}()
	select {
	case ok := <-seen:
		if !ok {
			t.Fatal("the pane never reached the terminal")
		}
	case <-time.After(10 * time.Second):
		t.Fatal("timed out waiting for the pane")
	}
	_ = proc.Close()
	if err := run("has-session", "-t", "="+session); err != nil {
		t.Fatalf("the session ended with the client: %v", err)
	}
	out, _ := exec.Command(tmux, "-S", socket, "list-clients", "-t", "="+session).Output()
	if strings.TrimSpace(string(out)) != "" {
		t.Fatalf("a client is still attached: %s", out)
	}
}
