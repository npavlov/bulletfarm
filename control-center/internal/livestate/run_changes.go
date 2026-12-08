package livestate

import (
	"context"
	"errors"
	"strconv"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ErrInvalidChangePath identifies a patch request outside the run's changes.
var ErrInvalidChangePath = errors.New("invalid changed-file path")

// ErrInvalidChangeContext identifies a context outside 3 to 500 lines or "all".
var ErrInvalidChangeContext = errors.New("invalid diff context")

// ValidChangeContext reports whether lines is empty (the default), "all", or
// a whole number of lines from 3 to 500.
func ValidChangeContext(lines string) bool {
	if lines == "" || lines == "all" {
		return true
	}
	if len(lines) > 3 || strings.TrimLeft(lines, "0123456789") != "" {
		return false
	}
	n, err := strconv.Atoi(lines)
	return err == nil && n >= 3 && n <= 500
}

// GetRunChanges reads only the selected run's existing owned worktree through
// the pack command. The service never invokes repository commands directly.
// lines sets the context of the selected patch and is ignored without a path.
func (c *Client) GetRunChanges(ctx context.Context, id, path, lines string) (apigen.RunChanges, error) {
	const op = "gc bulletfarm changes"
	if id == "" || strings.HasPrefix(id, "-") {
		return apigen.RunChanges{}, ErrNotFound
	}
	if !ValidChangeContext(lines) {
		return apigen.RunChanges{}, ErrInvalidChangeContext
	}
	args := []string{"bulletfarm", "changes", id}
	if path != "" {
		args = append(args, "--path", path)
		if lines != "" {
			args = append(args, "--context", lines)
		}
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
	if path == "" {
		// A list read never carries a patch, whatever the command printed.
		result.Selected = nil
	}
	return result, nil
}
