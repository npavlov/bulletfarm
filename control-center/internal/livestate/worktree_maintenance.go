package livestate

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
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

func (c *Client) CleanStaleWorktrees(ctx context.Context) error {
	args := append(c.rigArgs(), "bulletfarm", "worktree", "clean-stale")
	_, err := c.run(ctx, "gc bulletfarm worktree clean-stale", args...)
	return err
}
