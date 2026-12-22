package server

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

// consoleSource answers PrepareAgentConsole with target, or err.
type consoleSource struct {
	livestate.Source
	mu       sync.Mutex
	target   livestate.AgentConsoleTarget
	err      error
	prepared []string
}

func (s *consoleSource) PrepareAgentConsole(_ context.Context, id string) (livestate.AgentConsoleTarget, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.prepared = append(s.prepared, id)
	target := s.target
	target.Agent = id
	return target, s.err
}

// scriptedConsole shows the screens a test puts in it.
type scriptedConsole struct {
	mu     sync.Mutex
	screen apigen.AgentConsoleEvent
	err    error
}

func (c *scriptedConsole) Screen(context.Context) (apigen.AgentConsoleEvent, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.screen, c.err
}

func (c *scriptedConsole) show(err error, lines ...string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.screen, c.err = apigen.AgentConsoleEvent{Type: apigen.ConsoleScreen, Cols: 80, Rows: 24, Lines: lines}, err
}

type consoleHarness struct {
	srv    *httptest.Server
	source *consoleSource
}

func newConsoleHarness(t *testing.T, source *consoleSource, open ConsoleOpener) *consoleHarness {
	t.Helper()
	h := &consoleHarness{source: source, srv: httptest.NewServer(Handler(Options{Source: source, Console: open}))}
	t.Cleanup(h.srv.Close)
	return h
}

func (h *consoleHarness) create(t *testing.T, agent, origin string) (*http.Response, apigen.AgentConsole, apigen.Error) {
	t.Helper()
	req, _ := http.NewRequest("POST", h.srv.URL+"/api/v1/agents/"+agent+"/console", nil)
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var body struct {
		apigen.AgentConsole
		apigen.Error
	}
	_ = json.NewDecoder(res.Body).Decode(&body)
	return res, body.AgentConsole, body.Error
}

func (h *consoleHarness) token(t *testing.T, agent string) string {
	t.Helper()
	res, console, _ := h.create(t, agent, h.srv.URL)
	if res.StatusCode != http.StatusOK || console.Token == "" || console.AgentId != agent {
		t.Fatalf("console: %d %+v", res.StatusCode, console)
	}
	return console.Token
}

func (h *consoleHarness) dial(ctx context.Context, agent, token, origin string) (*websocket.Conn, *http.Response, error) {
	header := http.Header{}
	if origin != "" {
		header.Set("Origin", origin)
	}
	return websocket.Dial(ctx, "ws"+strings.TrimPrefix(h.srv.URL, "http")+"/api/v1/agents/"+agent+"/console/stream?token="+token, &websocket.DialOptions{HTTPHeader: header})
}

func (h *consoleHarness) watch(ctx context.Context, t *testing.T, agent string) *websocket.Conn {
	t.Helper()
	conn, _, err := h.dial(ctx, agent, h.token(t, agent), h.srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	conn.SetReadLimit(1 << 20)
	t.Cleanup(func() { _ = conn.CloseNow() })
	return conn
}

func readConsole(ctx context.Context, t *testing.T, conn *websocket.Conn) apigen.AgentConsoleEvent {
	t.Helper()
	kind, data, err := conn.Read(ctx)
	var event apigen.AgentConsoleEvent
	if err != nil || kind != websocket.MessageText || json.Unmarshal(data, &event) != nil {
		t.Fatalf("console event: %v %q %v", kind, data, err)
	}
	return event
}

func testContext(t *testing.T) context.Context {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	t.Cleanup(cancel)
	return ctx
}

// What a terminal in a browser would send for typing, pasting and the mouse.
var consoleInput = map[string]struct {
	kind websocket.MessageType
	data string
}{
	"keystrokes":      {websocket.MessageBinary, "rm -rf work\r"},
	"typed as text":   {websocket.MessageText, "rm -rf work\r"},
	"interrupt":       {websocket.MessageBinary, "\x03"},
	"bracketed paste": {websocket.MessageBinary, "\x1b[200~pasted\r\x1b[201~"},
	"mouse":           {websocket.MessageBinary, "\x1b[<0;4;5M\x1b[<0;4;5m"},
	"resize":          {websocket.MessageText, `{"type":"resize","cols":20,"rows":5}`},
}

func TestConsoleShowsTheScreenAndSaysWhenTheAgentEnds(t *testing.T) {
	ctx := testContext(t)
	console := &scriptedConsole{}
	console.show(nil, "thinking", "")
	h := newConsoleHarness(t, &consoleSource{}, func(livestate.AgentConsoleTarget) ConsoleReader { return console })
	conn := h.watch(ctx, t, "demo-1")
	if got := readConsole(ctx, t, conn); got.Type != apigen.ConsoleScreen || got.Cols != 80 || got.Rows != 24 || got.Lines[0] != "thinking" {
		t.Fatalf("first screen = %+v", got)
	}
	// An unchanged screen is not sent again: the next message is the change.
	time.Sleep(2 * consoleBusy)
	console.show(nil, "writing", "")
	if got := readConsole(ctx, t, conn); got.Lines[0] != "writing" {
		t.Fatalf("changed screen = %+v", got)
	}
	// The program ended and left its last screen.
	console.show(errConsoleEnded, "done", "")
	if got := readConsole(ctx, t, conn); got.Type != apigen.ConsoleScreen || got.Lines[0] != "done" {
		t.Fatalf("last screen = %+v", got)
	}
	if got := readConsole(ctx, t, conn); got.Type != apigen.ConsoleEnded {
		t.Fatalf("end = %+v", got)
	}
	if _, _, err := conn.Read(ctx); websocket.CloseStatus(err) != websocket.StatusNormalClosure {
		t.Fatalf("after the end: %v", err)
	}
}

func TestConsoleGivesUpWhenTheScreenCannotBeRead(t *testing.T) {
	ctx := testContext(t)
	console := &scriptedConsole{err: errors.New("tmux could not start")}
	h := newConsoleHarness(t, &consoleSource{}, func(livestate.AgentConsoleTarget) ConsoleReader { return console })
	conn := h.watch(ctx, t, "demo-1")
	if _, _, err := conn.Read(ctx); websocket.CloseStatus(err) != websocket.StatusInternalError {
		t.Fatalf("unreadable screen: %v", err)
	}
}

// Any message from the browser closes the connection.
func TestConsoleClosesOnAnyInput(t *testing.T) {
	console := &scriptedConsole{}
	console.show(nil, "working")
	h := newConsoleHarness(t, &consoleSource{}, func(livestate.AgentConsoleTarget) ConsoleReader { return console })
	for name, input := range consoleInput {
		t.Run(name, func(t *testing.T) {
			ctx := testContext(t)
			conn := h.watch(ctx, t, "demo-1")
			readConsole(ctx, t, conn)
			if err := conn.Write(ctx, input.kind, []byte(input.data)); err != nil {
				t.Fatal(err)
			}
			if _, _, err := conn.Read(ctx); websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
				t.Fatalf("after input: %v", err)
			}
		})
	}
}

// Only the local identity on a loopback connection: a device is refused,
// paired or not, even when a proxy on the host forwards it.
func TestConsoleServesOnlyTheLocalIdentity(t *testing.T) {
	source := &consoleSource{}
	opened := 0
	a := &api{source: source, consoles: &consoleGrants{}, console: func(livestate.AgentConsoleTarget) ConsoleReader { opened++; return &scriptedConsole{} }}
	paired := auth.WithIdentity(context.Background(), auth.Identity{Principal: auth.AdminPrincipal, Kind: "device", Subject: "phone"})
	for _, ctx := range []context.Context{context.Background(), paired} {
		res, err := a.CreateAgentConsole(ctx, apigen.CreateAgentConsoleRequestObject{AgentId: "demo-1"})
		if _, ok := res.(apigen.CreateAgentConsole403JSONResponse); !ok || err != nil {
			t.Fatalf("console for a nonlocal caller: %T %v", res, err)
		}
	}
	if len(source.prepared) != 0 {
		t.Fatalf("nonlocal callers reached the pack: %v", source.prepared)
	}
	local := auth.WithIdentity(context.Background(), auth.Identity{Kind: "local"})
	for _, tc := range []struct {
		name, peer string
		ctx        context.Context
	}{
		{"unpaired device", "192.0.2.9:4000", context.Background()},
		{"paired device", "192.0.2.9:4000", paired},
		{"paired device through a local proxy", "127.0.0.1:4000", paired},
		{"local identity from another peer", "192.0.2.9:4000", local},
	} {
		token, _, err := a.consoles.issue(livestate.AgentConsoleTarget{Agent: "demo-1"})
		if err != nil {
			t.Fatal(err)
		}
		r := httptest.NewRequest("GET", "/api/v1/agents/demo-1/console/stream?token="+token, nil)
		r.RemoteAddr, r.Host = tc.peer, "127.0.0.1:7788"
		r.Header.Set("Origin", "http://127.0.0.1:7788")
		r.SetPathValue("agentId", "demo-1")
		w := httptest.NewRecorder()
		a.streamAgentConsole(slog.Default()).ServeHTTP(w, r.WithContext(tc.ctx))
		if w.Code != http.StatusForbidden {
			t.Errorf("%s: %d", tc.name, w.Code)
		}
	}
	if opened != 0 {
		t.Fatalf("a refused viewer read the screen %d times", opened)
	}
}

// Through the whole handler: a remote request gets 403 on both routes.
func TestConsoleRefusesOtherDevices(t *testing.T) {
	source := &consoleSource{}
	h := Handler(Options{Source: source, Authorizers: []auth.Authorizer{auth.Loopback{}, pairedPhone{}}})
	for _, device := range []string{"", "phone"} {
		for method, path := range map[string]string{"POST": "/api/v1/agents/demo-1/console", "GET": "/api/v1/agents/demo-1/console/stream?token=x"} {
			r := httptest.NewRequest(method, path, nil)
			r.RemoteAddr, r.Host = "192.0.2.9:4000", "192.0.2.1:7788"
			r.Header.Set("Origin", "http://192.0.2.1:7788")
			r.Header.Set("X-Forwarded-For", "127.0.0.1")
			r.Header.Set("X-Test-Device", device)
			w := httptest.NewRecorder()
			h.ServeHTTP(w, r)
			if w.Code != http.StatusForbidden {
				t.Errorf("%s %s from device %q: %d", method, path, device, w.Code)
			}
		}
	}
	if len(source.prepared) != 0 {
		t.Fatalf("remote callers reached the pack: %v", source.prepared)
	}
}

// pairedPhone authorizes a request as a paired device by a test header.
type pairedPhone struct{}

func (pairedPhone) Authorize(r *http.Request) (auth.Identity, error) {
	if r.Header.Get("X-Test-Device") == "" {
		return auth.Identity{}, auth.ErrNotAuthorized
	}
	return auth.Identity{Principal: auth.AdminPrincipal, Kind: "device", Subject: r.Header.Get("X-Test-Device")}, nil
}

func TestConsoleRefusesForeignOriginsAndTokens(t *testing.T) {
	ctx := testContext(t)
	console := &scriptedConsole{}
	console.show(nil, "working")
	h := newConsoleHarness(t, &consoleSource{}, func(livestate.AgentConsoleTarget) ConsoleReader { return console })
	used := h.token(t, "demo-1")
	conn, _, err := h.dial(ctx, "demo-1", used, h.srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	for _, tc := range []struct {
		name, agent, token, origin string
	}{
		{"used token", "demo-1", used, h.srv.URL},
		{"another agent's token", "demo-2", h.token(t, "demo-1"), h.srv.URL},
		{"no token", "demo-1", "", h.srv.URL},
		{"cross-origin page", "demo-1", h.token(t, "demo-1"), "http://attacker.example"},
		{"no origin", "demo-1", h.token(t, "demo-1"), ""},
	} {
		if _, res, err := h.dial(ctx, tc.agent, tc.token, tc.origin); err == nil || res == nil || res.StatusCode != http.StatusForbidden {
			t.Errorf("%s: %v %v", tc.name, res, err)
		}
	}
	if res, _, _ := h.create(t, "demo-1", "http://attacker.example"); res.StatusCode != http.StatusForbidden {
		t.Errorf("cross-origin token request: %d", res.StatusCode)
	}
}

func TestConsoleSaysWhyItCannotOpen(t *testing.T) {
	source := &consoleSource{}
	h := newConsoleHarness(t, source, nil)
	for _, tc := range []struct {
		err    error
		status int
		code   string
	}{
		{livestate.ErrNotFound, 404, "not_found"},
		{&livestate.TerminalError{Code: "agent_inactive", Message: "The agent is not running, so it has no console."}, 409, "agent_inactive"},
		{&livestate.TerminalError{Code: "tmux_missing", Message: "install tmux and try again"}, 409, "tmux_missing"},
		{&livestate.UpstreamError{Op: "gc", Err: errors.New("exit 1")}, 502, ""},
	} {
		source.err = tc.err
		if res, _, problem := h.create(t, "demo-1", h.srv.URL); res.StatusCode != tc.status || (tc.code != "" && problem.Error != tc.code) {
			t.Errorf("%v: %d %+v", tc.err, res.StatusCode, problem)
		}
	}
}

func TestConsoleLinesKeepTextAndColoursOnly(t *testing.T) {
	in := strings.Join([]string{
		"\x1b[1;38;5;208mbold\x1b[0m plain",
		"\x1b]8;;https://attacker.example\x1b\\link\x1b]8;;\x1b\\ \x1b]52;c;c2VjcmV0\x07end",
		"\x1b[2J\x1b[6n\x1b[?1049hmoved\x1bc",
		"\x0elqk\x0f box",
		"\x1bPq#0;2;0;0;0\x1b\\sixel\x1b[",
	}, "\n")
	want := []string{"\x1b[1;38;5;208mbold\x1b[0m plain", "link end", "moved", "┌─┐ box", "sixel"}
	if got := consoleLines(in); !slices.Equal(got, want) {
		t.Fatalf("lines\n got %q\nwant %q", got, want)
	}
}

func TestParseConsoleRefusesAnotherSession(t *testing.T) {
	facts := "80 2 3 1 1 0\n"
	screen, err := parseConsole([]byte("GC_SESSION_ID=demo-1\n"+facts+"one\ntwo\n"), "demo-1")
	if err != nil || screen.Cols != 80 || screen.Rows != 2 || screen.CursorCol != 3 || screen.CursorRow != 1 || !screen.CursorVisible || !slices.Equal(screen.Lines, []string{"one", "two"}) {
		t.Fatalf("screen = %+v, %v", screen, err)
	}
	if screen, err = parseConsole([]byte("GC_SESSION_ID=demo-2\n"+facts+"secret\n"), "demo-1"); !errors.Is(err, errConsoleEnded) || screen.Lines != nil {
		t.Fatalf("another session's screen = %+v, %v", screen, err)
	}
	if _, err = parseConsole([]byte("GC_SESSION_ID=demo-1\n80 2 3 1 1 1\none\n\n"), "demo-1"); !errors.Is(err, errConsoleEnded) {
		t.Fatalf("dead pane: %v", err)
	}
	if _, err = parseConsole([]byte("GC_SESSION_ID=demo-1\nbroken\n"), "demo-1"); err == nil || errors.Is(err, errConsoleEnded) {
		t.Fatalf("unreadable facts: %v", err)
	}
}

// The reader runs one tmux command line, and only commands that print.
func TestConsoleRunsOnlyReadingTmuxCommands(t *testing.T) {
	dir := t.TempDir()
	tmux := filepath.Join(dir, "tmux")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" >> '" + dir + "/calls'\nprintf 'GC_SESSION_ID=demo-1\\n80 1 0 0 1 0\\nhello\\n'\n"
	if err := os.WriteFile(tmux, []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	screen, err := openTmuxConsole(livestate.AgentConsoleTarget{Agent: "demo-1", Target: "$5", Tmux: tmux, Socket: "/tmp/demo-socket"}).Screen(context.Background())
	if err != nil || !slices.Equal(screen.Lines, []string{"hello"}) {
		t.Fatalf("screen = %+v, %v", screen, err)
	}
	raw, err := os.ReadFile(filepath.Join(dir, "calls"))
	if err != nil {
		t.Fatal(err)
	}
	args := strings.Split(strings.TrimSpace(string(raw)), "\n")
	if args[0] != "-S" || args[1] != "/tmp/demo-socket" {
		t.Fatalf("socket: %q", args)
	}
	var commands []string
	for i, arg := range args[2:] {
		if i == 0 || args[i+1] == ";" {
			commands = append(commands, arg)
		}
	}
	if !slices.Equal(commands, []string{"show-environment", "display-message", "capture-pane"}) || !slices.Contains(args, "-p") {
		t.Fatalf("tmux commands = %q", commands)
	}
}

// Against a tmux server of the test's own: nothing a browser sends reaches the
// agent, and watching changes neither its window nor its session.
func TestConsoleNeverTouchesTheAgent(t *testing.T) {
	tmux, err := exec.LookPath("tmux")
	if err != nil || testing.Short() {
		t.Skip("tmux is not installed")
	}
	dir, err := os.MkdirTemp("/tmp", "bf-console-") // socket paths must stay short
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	socket, received := dir+"/s", dir+"/received"
	run := func(args ...string) string {
		out, err := exec.Command(tmux, append([]string{"-S", socket, "-f", "/dev/null"}, args...)...).Output()
		if err != nil {
			t.Fatalf("tmux %v: %v", args, err)
		}
		return strings.TrimSpace(string(out))
	}
	// The "agent" keeps every byte it is given; its terminal echoes them too.
	if out, err := exec.Command(tmux, "-S", socket, "-f", "/dev/null", "new-session", "-d", "-s", "worker", "-x", "91", "-y", "17",
		"printf 'agent at work\\n\\033[?1000h\\033[?2004h'; exec cat > '"+received+"'").CombinedOutput(); err != nil {
		t.Skipf("tmux cannot start here: %v %s", err, out)
	}
	defer func() { _ = exec.Command(tmux, "-S", socket, "kill-server").Run() }()
	run("set-environment", "-t", "worker", "GC_SESSION_ID", "demo-1")
	id := run("display-message", "-p", "-t", "worker:", "#{session_id}")
	facts := func() string {
		return run("display-message", "-p", "-t", "worker:", "#{window_width}x#{window_height} attached=#{session_attached} last=#{session_last_attached} dead=#{pane_dead}")
	}
	screen := func() string { return run("capture-pane", "-p", "-t", "worker:") }

	ctx := testContext(t)
	h := newConsoleHarness(t, &consoleSource{target: livestate.AgentConsoleTarget{Session: "worker", Target: id, Tmux: tmux, Socket: socket}}, nil)
	for deadline := time.Now().Add(5 * time.Second); !strings.Contains(screen(), "agent at work"); {
		if time.Now().After(deadline) {
			t.Fatalf("the fake agent did not start: %q", screen())
		}
		time.Sleep(20 * time.Millisecond)
	}
	before, shown := facts(), screen()
	var cols, rows int
	if n, err := fmt.Sscanf(before, "%dx%d attached=0", &cols, &rows); n != 2 || err != nil {
		t.Fatalf("before = %s", before)
	}

	for name, input := range consoleInput {
		conn := h.watch(ctx, t, "demo-1")
		first := readConsole(ctx, t, conn)
		if first.Cols != cols || first.Rows != rows || len(first.Lines) != rows || !strings.HasPrefix(first.Lines[0], "agent at work") {
			t.Fatalf("%s: first screen = %+v", name, first)
		}
		if during := facts(); during != before {
			t.Fatalf("%s: while watching %s, before %s", name, during, before)
		}
		if err := conn.Write(ctx, input.kind, []byte(input.data)); err != nil {
			t.Fatal(err)
		}
		if _, _, err := conn.Read(ctx); websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
			t.Fatalf("%s: %v", name, err)
		}
	}
	time.Sleep(300 * time.Millisecond)
	if data, err := os.ReadFile(received); err != nil || len(bytes.TrimSpace(data)) != 0 {
		t.Fatalf("the agent received %q (%v)", data, err)
	}
	if after := screen(); after != shown {
		t.Fatalf("the agent's screen changed\nbefore %q\nafter  %q", shown, after)
	}
	if after := facts(); after != before {
		t.Fatalf("after watching %s, before %s", after, before)
	}

	// Leaving the view leaves the agent running; the agent's own end is told.
	leaving := h.watch(ctx, t, "demo-1")
	readConsole(ctx, t, leaving)
	_ = leaving.Close(websocket.StatusNormalClosure, "")
	staying := h.watch(ctx, t, "demo-1")
	readConsole(ctx, t, staying)
	if after := facts(); after != before {
		t.Fatalf("after a viewer left %s, before %s", after, before)
	}
	run("new-session", "-d", "-s", "other") // keeps the server alive
	run("kill-session", "-t", "worker")
	if got := readConsole(ctx, t, staying); got.Type != apigen.ConsoleEnded {
		t.Fatalf("after the session ended: %+v", got)
	}
}
