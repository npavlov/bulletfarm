package livestate

import (
	"context"
	"errors"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ErrInvalidChangePath identifies a patch request outside the run's changes.
var ErrInvalidChangePath = errors.New("invalid changed-file path")

// GetRunChanges reads only the selected run's existing owned worktree through
// the pack command. The service never invokes repository commands directly.
func (c *Client) GetRunChanges(ctx context.Context, id, path string) (apigen.RunChanges, error) {
	const op = "gc bulletfarm changes"
	if id == "" || strings.HasPrefix(id, "-") {
		return apigen.RunChanges{}, ErrNotFound
	}
	args := []string{"bulletfarm", "changes", id}
	if path != "" {
		args = append(args, "--path", path)
	}
	args = c.rigArgs(append(args, "--json")...)
	var result apigen.RunChanges
	if err := c.runJSON(ctx, op, &result, args...); err != nil {
		if notFound := notFoundOr(err); errors.Is(notFound, ErrNotFound) {
			return apigen.RunChanges{}, ErrNotFound
		}
		var up *UpstreamError
		if errors.As(err, &up) && strings.Contains(up.Detail, "path is not changed in run") {
			return apigen.RunChanges{}, ErrInvalidChangePath
		}
		return apigen.RunChanges{}, err
	}
	if result.RunId != id {
		return apigen.RunChanges{}, asUpstream(op, errors.New("changes response identifies a different run"))
	}
	if result.Files == nil {
		result.Files = []apigen.RunChange{}
	}
	return result, nil
}
