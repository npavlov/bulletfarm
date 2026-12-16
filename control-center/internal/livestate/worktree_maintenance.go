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

// ErrWorktreesKept is stale cleanup keeping at least one worktree, because
// removing it would lose work. The others were still removed.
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
	// Each kept worktree is one "bulletfarm: worktree: ..." line.
	stderr := gcexec.CleanStderr(exit.Stderr)
	kept := 0
	for _, line := range strings.Split(stderr, "\n") {
		if strings.HasPrefix(strings.TrimSpace(line), "bulletfarm: ") {
			kept++
		}
	}
	problem := refused(ErrWorktreesKept, "Cleanup kept a worktree", op, exit)
	if action, ok := problem.(*ActionError); ok && kept > 1 {
		reason, _ := refusalReason(stderr)
		action.Message = sentence(fmt.Sprintf("Cleanup kept %d worktrees; the first was kept because %s", kept, reason))
	}
	return problem
}
