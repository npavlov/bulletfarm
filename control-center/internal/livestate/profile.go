package livestate

import (
	"context"
	"errors"
	"fmt"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ErrProfileAction is a refusal from the pack: an invalid or stale profile,
// a verification already running, or approval without a passing report.
var ErrProfileAction = errors.New("profile action rejected")

var profileDigest = regexp.MustCompile(`^[0-9a-f]{64}$`)

// ProjectProfile runs `bulletfarm profile ACTION --json` for the configured
// rig. The pack keeps the draft, the confirmed digest, the report and the
// verification log; nothing here holds profile state. Verification starts in
// the background and is followed by reading the profile again.
func (c *Client) ProjectProfile(ctx context.Context, action, content, digest string) (apigen.ProjectProfile, error) {
	var state apigen.ProjectProfile
	if digest != "" && !profileDigest.MatchString(digest) {
		return state, fmt.Errorf("%w: expected a SHA-256 digest", ErrProfileAction)
	}
	args := append(c.rigArgs(), "bulletfarm", "profile")
	switch action {
	case "show":
		args = append(args, "show")
	case "verify":
		args = append(args, "verify", "--background")
	case "approve":
		if digest == "" {
			return state, fmt.Errorf("%w: approval needs the digest of the displayed profile", ErrProfileAction)
		}
		args = append(args, "approve", "--if-sha256", digest)
	case "discover":
		// Discovery prepares an inspection worktree and assigns the scout.
		ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
		args = append(args, "discover")
	case "edit":
		if digest == "" {
			return state, fmt.Errorf("%w: an edit needs the digest of the displayed profile", ErrProfileAction)
		}
		file, err := os.CreateTemp("", "bulletfarm-profile-*.toml")
		if err != nil {
			return state, err
		}
		defer os.Remove(file.Name())
		_, err = file.WriteString(content)
		closeErr := file.Close()
		if err != nil {
			return state, err
		}
		if closeErr != nil {
			return state, closeErr
		}
		args = append(args, "edit", "--file", file.Name(), "--if-sha256", digest)
	default:
		return state, fmt.Errorf("%w: unknown action", ErrProfileAction)
	}
	err := c.runJSON(ctx, "gc bulletfarm profile "+action, &state, append(args, "--json")...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 1 {
		if message := profileRefusal(exit.Stderr); message != "" {
			return state, fmt.Errorf("%w: %s", ErrProfileAction, message)
		}
	}
	if err == nil && (state.ProfileSha256 == "" || state.State == "") {
		return state, asUpstream("gc bulletfarm profile "+action, errors.New("unexpected profile state"))
	}
	return state, err
}

// profileRefusal is the pack's own sentence ("profile: ..."), without the prefix.
func profileRefusal(stderr string) string {
	lines := strings.Split(strings.TrimSpace(stderr), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		if rest, ok := strings.CutPrefix(strings.TrimSpace(lines[i]), "profile: "); ok {
			return rest
		}
	}
	return ""
}
