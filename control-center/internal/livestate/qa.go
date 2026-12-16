package livestate

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrQAUnavailable = errors.New("manual QA unavailable")

func (c *Client) StartManualQA(ctx context.Context, id string) (apigen.ManualQAReport, error) {
	var result apigen.ManualQAReport
	if !runName.MatchString(id) {
		return result, rejected(ErrQAUnavailable, "invalid source run")
	}
	ctx = gcexec.WithTimeout(ctx, 90*time.Second)
	args := append(c.rigArgs(), "bulletfarm", "qa", id, "--json")
	err := c.runJSON(ctx, "gc bulletfarm qa", &result, args...)
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "qa:") {
		return result, refused(ErrQAUnavailable, "Could not start Manual QA", "gc bulletfarm qa", failure)
	}
	if err == nil && (result.SourceRunId != id || result.QaRunId == "" || !result.State.Valid()) {
		err = asUpstream("Manual QA", errors.New("unexpected QA run"))
	}
	return result, err
}

func (c *Client) ManualQAHistory(ctx context.Context, id string) (apigen.ManualQAHistory, error) {
	var result apigen.ManualQAHistory
	if !runName.MatchString(id) {
		return result, asUpstream("Manual QA", errors.New("invalid source run"))
	}
	args := append(c.rigArgs(), "bulletfarm", "qa", "reports", id, "--json")
	err := c.runJSON(ctx, "gc bulletfarm qa reports", &result, args...)
	if missingRun(err, id) {
		return result, ErrNotFound
	}
	if err == nil && (result.SourceRunId != id || result.Reports == nil) {
		err = asUpstream("Manual QA", errors.New("unexpected QA history"))
	}
	return result, err
}
