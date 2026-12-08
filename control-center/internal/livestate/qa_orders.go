package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var ErrInvalidQaOrder = errors.New("invalid QA order")
var qaName = regexp.MustCompile(`^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$`)

// ListQaOrders reads disabled and enabled QA watches through the same pack
// validator as the CLI. Review and QA orders intentionally remain separate.
func (c *Client) ListQaOrders(ctx context.Context) ([]apigen.QaOrder, error) {
	const op = "gc bulletfarm qa-order list"
	var result struct {
		Orders []apigen.QaOrder `json:"orders"`
	}
	if err := c.runJSON(ctx, op, &result, "bulletfarm", "qa-order", "list", "--json"); err != nil {
		return nil, err
	}
	if result.Orders == nil {
		return nil, asUpstream(op, errors.New("missing orders array"))
	}
	return result.Orders, nil
}

// ChangeQaOrder delegates strict validation and atomic installation to the pack.
func (c *Client) ChangeQaOrder(ctx context.Context, action, name string, settings *apigen.QaOrderSettings) error {
	if !qaName.MatchString(name) {
		return rejected(ErrInvalidQaOrder, "expected a qa- name with lowercase letters, digits or hyphens")
	}
	args := []string{"bulletfarm", "qa-order", action, name}
	switch action {
	case "create", "edit":
		if settings == nil || settings.Repository == "" || !settings.Forge.Valid() {
			return rejected(ErrInvalidQaOrder, "choose a forge and repository")
		}
		data, err := json.Marshal(settings)
		if err != nil {
			return err
		}
		args = append(args, "--settings", string(data))
	case "enable", "disable", "remove":
	default:
		return rejected(ErrInvalidQaOrder, "unknown action")
	}
	_, err := c.run(ctx, "gc bulletfarm qa-order "+action, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) {
		message := strings.TrimSpace(exit.Stderr)
		if strings.Contains(message, "order:") || strings.Contains(message, ".toml:") {
			return refused(ErrInvalidQaOrder, "Could not "+action+" the automation", "gc bulletfarm qa-order "+action, exit)
		}
	}
	return err
}
