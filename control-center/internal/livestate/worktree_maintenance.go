package livestate

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// The pack owns the convoy, Git ownership and unpushed-work checks.
func (c *Client) ListStaleWorktrees(ctx context.Context) ([]apigen.StaleWorktree, error) {
	const op = "gc bulletfarm worktree list-stale"
	args := append(c.rigArgs(), "bulletfarm", "worktree", "list-stale", "--json")
	var result struct {
		Worktrees []apigen.StaleWorktree `json:"worktrees"`
	}
	if err := c.runJSON(ctx, op, &result, args...); err != nil {
		return nil, err
	}
	if result.Worktrees == nil {
		return nil, asUpstream(op, errors.New("missing worktrees array"))
	}
	return result.Worktrees, nil
}

// ErrWorktreesKept is stale cleanup keeping at least one listed worktree,
// because removing it would lose work. The others were still removed. Runs the
// list leaves out (an open PR/MR) are retained without failing the cleanup.
var ErrWorktreesKept = errors.New("worktrees kept")

func (c *Client) CleanStaleWorktrees(ctx context.Context) error {
	const op = "gc bulletfarm worktree clean-stale"
	args := append(c.rigArgs(), "bulletfarm", "worktree", "clean-stale")
	ctx = gcexec.WithTimeout(ctx, workflowTimeout) // one forge read per closed run
	_, err := c.run(ctx, op, args...)
	var exit *gcexec.ExitError
	if !errors.As(err, &exit) || exit.ExitCode != 1 || !packRefusal(exit.Stderr, "worktree") {
		return err
	}
	// Each kept worktree is one "bulletfarm: worktree: ..." line. A retained
	// run's forge error can stand between them.
	var kept []string
	for _, line := range strings.Split(gcexec.CleanStderr(exit.Stderr), "\n") {
		if line = strings.TrimSpace(line); strings.HasPrefix(line, "bulletfarm: worktree: ") {
			kept = append(kept, line)
		}
	}
	problem := refused(ErrWorktreesKept, "Cleanup kept a worktree", op, exit)
	if action, ok := problem.(*ActionError); ok && len(kept) > 0 {
		reason, _ := refusalReason(kept[0])
		action.Message = sentence("Cleanup kept a worktree: " + reason)
		if len(kept) > 1 {
			action.Message = sentence(fmt.Sprintf("Cleanup kept %d worktrees; the first was kept because %s", len(kept), reason))
		}
	}
	return problem
}
