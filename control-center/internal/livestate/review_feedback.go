package livestate

import (
	"context"
	"errors"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var (
	ErrReviewFeedback = errors.New("review feedback unavailable")
	feedbackDigest    = regexp.MustCompile("^[a-f0-9]{64}$")
	commentID         = regexp.MustCompile("^(github-(inline|conversation|review)|gitlab-note):[0-9]+$")
)

func (c *Client) reviewFeedbackCommand(ctx context.Context, id, lead string, target any, flags ...string) error {
	if !runName.MatchString(id) {
		return rejected(ErrReviewFeedback, "invalid run ID")
	}
	args := append(c.rigArgs(), "bulletfarm", "review-fixes", id)
	args = append(args, flags...)
	err := c.runJSON(ctx, "gc bulletfarm review-fixes", target, append(args, "--json")...)
	if len(flags) == 0 && missingRun(err, id) {
		return ErrNotFound
	}
	var failure *gcexec.ExitError
	if errors.As(err, &failure) && failure.ExitCode == 1 && strings.Contains(failure.Stderr, "review-fixes:") {
		return refused(ErrReviewFeedback, lead, "gc bulletfarm review-fixes", failure)
	}
	return err
}

func (c *Client) ListReviewFeedback(ctx context.Context, id string) (apigen.ReviewFeedback, error) {
	var result apigen.ReviewFeedback
	err := c.reviewFeedbackCommand(ctx, id, "Could not read the review feedback", &result)
	if err == nil && (result.RunId != id || !feedbackDigest.MatchString(result.Snapshot) || result.Comments == nil) {
		err = asUpstream("review-fixes", errors.New("invalid feedback snapshot"))
	}
	return result, err
}

func (c *Client) ApplyReviewFeedback(ctx context.Context, id string, selection apigen.ReviewFeedbackSelection) (apigen.DesignActionResult, error) {
	var result apigen.DesignActionResult
	if !feedbackDigest.MatchString(selection.Snapshot) || len(selection.Comments) == 0 {
		return result, rejected(ErrReviewFeedback, "supply the snapshot and selected comment IDs")
	}
	flags := []string{"--snapshot", selection.Snapshot}
	seen := map[string]bool{}
	for _, comment := range selection.Comments {
		if seen[comment] || !commentID.MatchString(comment) {
			return result, rejected(ErrReviewFeedback, "invalid or repeated comment ID")
		}
		seen[comment] = true
		flags = append(flags, "--comment", comment)
	}
	ctx = gcexec.WithTimeout(ctx, workflowTimeout)
	err := c.reviewFeedbackCommand(ctx, id, "Could not send the selected feedback to rework", &result, flags...)
	if err == nil && (result.RunId != id || result.Phase == "") {
		err = asUpstream("review-fixes", errors.New("unexpected rework result"))
	}
	return result, err
}
