package server

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

const (
	profileDigest = "1111111111111111111111111111111111111111111111111111111111111111"
	profileDraft  = "schema = 1\nlanguages = [\"Go\"]\n\n[surfaces]\nservice = [\"service/**\"]\n\n[commands]\nbuild = \"./scripts/build\"\ntest = \"./scripts/check\"\n"
	// What `bulletfarm profile show --json` prints for a draft whose build
	// left an output file behind, beside an older confirmed profile.
	profileShow = `{"state":"draft","source":"draft","profile":"schema = 1\n","profile_sha256":"` + profileDigest + `",
		"parsed":{"schema":1,"languages":["Go"],"surfaces":{"service":["service/**"]},"commands":{"build":"./scripts/build","test":"./scripts/check"}},
		"invalid":null,
		"verification":{"profile_sha256":"` + profileDigest + `","revision":"abc123","passed":false,
			"failure":"build left changes in the worktree: out/tool","dirty":["out/tool"],
			"commands":[{"name":"build","command":"./scripts/build","exit_code":0,"outcome":"passed","duration_ms":1200,"dirty":["out/tool"]},
				{"name":"test","command":"./scripts/check","exit_code":null,"outcome":"timeout","duration_ms":300000,"dirty":[]}]},
		"confirmed":{"profile":"schema = 1\n# old\n","profile_sha256":"2222222222222222222222222222222222222222222222222222222222222222"},
		"rig_revision":"abc123",
		"verification_run":{"running":false,"profile_sha256":"` + profileDigest + `","started_at":"2026-12-08T10:00:00Z","log":"profile verification: running build: ./scripts/build\n"},
		"local_paths":[{"name":"test","command":"/Users/sam.doe/tools/gen","path":"/Users/sam.doe/tools/gen"}],
		"discovery":null}`
)

// The production runner passes an edited profile in a private temporary file.
type profileFixtureRunner struct{ *gcexec.Fake }

func (r profileFixtureRunner) Run(ctx context.Context, args ...string) ([]byte, error) {
	if i := slices.Index(args, "--file"); i > 0 && i+1 < len(args) && slices.Contains(args, "profile") {
		content, err := os.ReadFile(args[i+1])
		if err != nil || string(content) != profileDraft {
			return nil, fmt.Errorf("unexpected profile file: %q %v", content, err)
		}
		args = slices.Clone(args)
		args[i+1] = "<edit>"
	}
	return r.Fake.Run(ctx, args...)
}

func profileFake() *gcexec.Fake {
	f := newFake()
	addProfileResponses(f)
	return f
}

func addProfileResponses(f *gcexec.Fake) {
	f.Set("bulletfarm profile show --json", profileShow)
	f.Set("bulletfarm profile edit --file <edit> --if-sha256 "+profileDigest+" --json", strings.Replace(profileShow, `"invalid":null`, `"invalid":null,"message":"Saved draft."`, 1))
	f.Set("bulletfarm profile verify --background --json", strings.Replace(profileShow, `"running":false`, `"running":true`, 1))
	f.Set("bulletfarm profile approve --if-sha256 "+profileDigest+" --json", strings.Replace(profileShow, `"state":"draft"`, `"state":"confirmed"`, 1))
	f.Set("bulletfarm profile discover --json", strings.Replace(profileShow, `"discovery":null`, `"discovery":{"bead_id":"wd-scout","routed":true,"candidate":false},"message":"Queued setup scout wd-scout."`, 1))
}

func newProfileServer(t *testing.T, f *gcexec.Fake) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(Handler(Options{Source: &livestate.Client{Runner: profileFixtureRunner{f}}, Store: pinger{}}))
	t.Cleanup(srv.Close)
	return srv
}

func profileRequest(t *testing.T, method, url string, body any, dst any) int {
	t.Helper()
	var payload bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&payload).Encode(body); err != nil {
			t.Fatal(err)
		}
	}
	req, err := http.NewRequest(method, url, &payload)
	if err != nil {
		t.Fatal(err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if err := json.NewDecoder(resp.Body).Decode(dst); err != nil {
		t.Fatalf("%s %s: %v", method, url, err)
	}
	return resp.StatusCode
}

func TestProjectProfileReadsDraftConfirmedAndReport(t *testing.T) {
	srv := newProfileServer(t, profileFake())
	var state apigen.ProjectProfile
	if code := getJSON(t, srv.URL+"/api/v1/profile", &state); code != http.StatusOK {
		t.Fatalf("code %d", code)
	}
	if state.State != apigen.ProjectProfileStateDraft || state.Confirmed == nil || state.Confirmed.ProfileSha256 == state.ProfileSha256 {
		t.Fatalf("draft and confirmed profile not told apart: %+v", state)
	}
	if state.Parsed == nil || state.Parsed.Commands["test"] != "./scripts/check" || state.Parsed.Surfaces["service"][0] != "service/**" {
		t.Fatalf("parsed profile missing: %+v", state.Parsed)
	}
	if len(state.LocalPaths) != 1 || state.LocalPaths[0].Name != "test" || state.LocalPaths[0].Path != "/Users/sam.doe/tools/gen" {
		t.Fatalf("path of this machine missing: %+v", state.LocalPaths)
	}
	report := state.Verification
	if report == nil || report.Passed || report.Failure != "build left changes in the worktree: out/tool" || len(report.Commands) != 2 {
		t.Fatalf("verification report missing: %+v", report)
	}
	build, test := report.Commands[0], report.Commands[1]
	if build.Dirty[0] != "out/tool" || build.ExitCode == nil || *build.ExitCode != 0 || build.DurationMs != 1200 {
		t.Fatalf("build result: %+v", build)
	}
	if test.Outcome != "timeout" || test.ExitCode != nil {
		t.Fatalf("a timed-out command has no exit code: %+v", test)
	}
	if state.VerificationRun == nil || state.VerificationRun.Running || !strings.Contains(state.VerificationRun.Log, "running build") {
		t.Fatalf("verification log missing: %+v", state.VerificationRun)
	}
}

func TestProjectProfileActions(t *testing.T) {
	f := profileFake()
	srv := newProfileServer(t, f)
	var state apigen.ProjectProfile
	if code := profileRequest(t, http.MethodPut, srv.URL+"/api/v1/profile", apigen.ProfileEdit{Content: profileDraft, Sha256: profileDigest}, &state); code != http.StatusOK || state.Message != "Saved draft." {
		t.Fatalf("edit: %d %+v", code, state)
	}
	state = apigen.ProjectProfile{}
	if code := profileRequest(t, http.MethodPost, srv.URL+"/api/v1/profile/verify", nil, &state); code != http.StatusAccepted || state.VerificationRun == nil || !state.VerificationRun.Running {
		t.Fatalf("verify: %d %+v", code, state)
	}
	state = apigen.ProjectProfile{}
	if code := profileRequest(t, http.MethodPost, srv.URL+"/api/v1/profile/approve", apigen.ProfileApproval{Sha256: profileDigest}, &state); code != http.StatusOK || state.State != apigen.ProjectProfileStateConfirmed {
		t.Fatalf("approve: %d %+v", code, state)
	}
	state = apigen.ProjectProfile{}
	if code := profileRequest(t, http.MethodPost, srv.URL+"/api/v1/profile/discover", nil, &state); code != http.StatusAccepted || state.Discovery == nil || state.Discovery.BeadId != "wd-scout" {
		t.Fatalf("discover: %d %+v", code, state)
	}
}

func TestProjectProfileRefusals(t *testing.T) {
	f := profileFake()
	refuse := func(cmdline, stderr string) {
		f.SetResponse(cmdline, gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: stderr}})
	}
	refuse("bulletfarm profile edit --file <edit> --if-sha256 "+profileDigest+" --json", "profile: invalid profile: line 2: unknown key foo\n")
	refuse("bulletfarm profile verify --background --json", "profile: a verification is already running\n")
	refuse("bulletfarm profile approve --if-sha256 "+profileDigest+" --json", "profile: rig revision changed since verification\n")
	f.SetResponse("bulletfarm profile discover --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2, Stderr: "gc: city is not running"}})
	srv := newProfileServer(t, f)
	cases := []struct {
		method, path string
		body         any
		code         int
		message      string
	}{
		{http.MethodPut, "/api/v1/profile", apigen.ProfileEdit{Content: profileDraft, Sha256: profileDigest}, http.StatusBadRequest, "Invalid profile: line 2: unknown key foo."},
		{http.MethodPut, "/api/v1/profile", apigen.ProfileEdit{Content: profileDraft, Sha256: "stale"}, http.StatusBadRequest, "Expected a SHA-256 digest."},
		{http.MethodPost, "/api/v1/profile/verify", nil, http.StatusBadRequest, "A verification is already running."},
		{http.MethodPost, "/api/v1/profile/approve", apigen.ProfileApproval{Sha256: profileDigest}, http.StatusBadRequest, "Rig revision changed since verification."},
		{http.MethodPost, "/api/v1/profile/approve", apigen.ProfileApproval{}, http.StatusBadRequest, "Approval needs the digest of the displayed profile."},
		{http.MethodPost, "/api/v1/profile/discover", nil, http.StatusBadGateway, "Gas City did not complete the request."},
	}
	for _, c := range cases {
		var problem apigen.Error
		if code := profileRequest(t, c.method, srv.URL+c.path, c.body, &problem); code != c.code || problem.Message != c.message {
			t.Errorf("%s %s: %d %+v, want %d %q", c.method, c.path, code, problem, c.code, c.message)
		}
	}
}
