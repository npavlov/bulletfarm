package livestate

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrAbortUnavailable = errors.New("abort unavailable")

func (c *Client) AbortRun(ctx context.Context, id string) (apigen.AbortResult, error) {
	var result apigen.AbortResult
	if !runName.MatchString(id) {
		return result, fmt.Errorf("%w: invalid run id", ErrAbortUnavailable)
	}
	ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
	args := append(c.rigArgs(), "bulletfarm", "abort", id, "--json")
	err := c.runJSON(ctx, "gc bulletfarm abort", &result, args...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "abort:") {
		return result, fmt.Errorf("%w: %s", ErrAbortUnavailable, strings.TrimSpace(failure.Stderr))
	}
	if err == nil && (!runName.MatchString(result.RunId) || !result.Track.Valid() || result.RetainedWorktrees == nil || result.StoppedSessions == nil) {
		return result, asUpstream("abort", errors.New("invalid abort result"))
	}
	return result, err
}
