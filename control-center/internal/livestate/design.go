package livestate

import (
	"context"
	"errors"
	"os"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrDesignAction = errors.New("design action rejected")

// designLeads names each design action in its refusal message.
var designLeads = map[string]string{
	"read":      "Could not read the design",
	"approve":   "Could not approve the design",
	"send-back": "Could not send the design back",
	"edit":      "Could not save the design",
}

func (c *Client) RunDesign(ctx context.Context, action, id, note, expected string, edit *apigen.DesignEdit) (apigen.DesignActionResult, error) {
	var state apigen.DesignActionResult
	if !runName.MatchString(id) {
		return state, rejected(ErrDesignAction, "invalid run ID")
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
		args = append(args, "send-back", id)
		if strings.TrimSpace(note) != "" {
			args = append(args, "--note", note)
		}
	case "edit":
		if edit == nil {
			return state, rejected(ErrDesignAction, "a design and digest are required")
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
		return state, rejected(ErrDesignAction, "unknown design action")
	}
	if action != "read" {
		ctx = gcexec.WithTimeout(ctx, workflowTimeout)
	}
	err := c.runJSON(ctx, "gc bulletfarm "+action, &state, append(args, "--json")...)
	if action == "read" && missingRun(err, id) {
		return state, ErrNotFound
	}
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 1 && strings.Contains(exit.Stderr, "design:") {
		return state, refused(ErrDesignAction, designLeads[action], "gc bulletfarm "+action, exit)
	}
	if err == nil && (state.RunId != id || state.Phase == "") {
		return state, asUpstream("design", errors.New("unexpected design state"))
	}
	return state, err
}
