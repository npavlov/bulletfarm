package livestate

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrDesignAction = errors.New("design action rejected")

func (c *Client) RunDesign(ctx context.Context, action, id, note, expected string, edit *apigen.DesignEdit) (apigen.DesignActionResult, error) {
	var state apigen.DesignActionResult
	if !runName.MatchString(id) {
		return state, fmt.Errorf("%w: invalid run ID", ErrDesignAction)
	}
	args := append(c.rigArgs(), "bulletfarm")
	switch action {
	case "read":
		args = append(args, "design", id)
	case "approve":
		args = append(args, "approve", id)
		if expected != "" {
			args = append(args, "--if-sha256", expected)
		}
	case "send-back":
		if strings.TrimSpace(note) == "" {
			return state, fmt.Errorf("%w: a revision note is required", ErrDesignAction)
		}
		args = append(args, "send-back", id, "--note", note)
	case "edit":
		if edit == nil {
			return state, fmt.Errorf("%w: a design and digest are required", ErrDesignAction)
		}
		file, err := os.CreateTemp("", "bulletfarm-design-*")
		if err != nil {
			return state, err
		}
		defer os.Remove(file.Name())
		_, err = file.WriteString(edit.Content)
		closeErr := file.Close()
		if err != nil {
			return state, err
		}
		if closeErr != nil {
			return state, closeErr
		}
		args = append(args, "design", id, "--file", file.Name(), "--if-sha256", edit.Sha256)
	default:
		return state, fmt.Errorf("%w: unknown action", ErrDesignAction)
	}
	err := c.runJSON(ctx, "gc bulletfarm "+action, &state, append(args, "--json")...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 1 && strings.Contains(exit.Stderr, "design:") {
		return state, fmt.Errorf("%w: %s", ErrDesignAction, strings.TrimSpace(exit.Stderr))
	}
	if err == nil && (state.RunId != id || state.Phase == "") {
		return state, asUpstream("design", errors.New("unexpected design state"))
	}
	return state, err
}
