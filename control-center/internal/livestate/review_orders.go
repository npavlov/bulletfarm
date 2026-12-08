package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// ListReviewOrders reads the pack's validated watch list. It includes the
// disabled watches which the engine omits from its scheduled order list.
func (c *Client) ListReviewOrders(ctx context.Context, pausedOnly bool) ([]apigen.ReviewOrder, error) {
	const op = "gc bulletfarm order list"
	var result struct {
		Orders []struct {
			apigen.ReviewOrder
			Reason string `json:"pause_reason"`
		} `json:"orders"`
	}
	args := []string{"bulletfarm", "order", "list", "--json"}
	if pausedOnly {
		args = append(args, "--paused-only")
	}
	if err := c.runJSON(ctx, op, &result, args...); err != nil {
		return nil, err
	}
	if result.Orders == nil {
		return nil, asUpstream(op, errors.New("missing orders array"))
	}
	orders := make([]apigen.ReviewOrder, 0, len(result.Orders))
	for _, row := range result.Orders {
		order := row.ReviewOrder
		order.PauseReason = row.Reason
		orders = append(orders, order)
	}
	return orders, nil
}

var ErrInvalidReviewOrder = errors.New("invalid review order")
var reviewName = regexp.MustCompile(`^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$`)

// ChangeReviewOrder delegates writes and validation to the same atomic pack
// command used by the CLI. Arguments are passed directly to the process.
func (c *Client) ChangeReviewOrder(ctx context.Context, action, name string, settings *apigen.ReviewOrderSettings) error {
	if !reviewName.MatchString(name) {
		return rejected(ErrInvalidReviewOrder, "expected a review- name with lowercase letters, digits or hyphens")
	}
	args := []string{"bulletfarm", "order", action, name}
	switch action {
	case "create", "edit":
		if settings == nil || settings.Repository == "" || !settings.Forge.Valid() {
			return rejected(ErrInvalidReviewOrder, "choose a forge and repository")
		}
		data, err := json.Marshal(settings)
		if err != nil {
			return err
		}
		args = append(args, "--settings", string(data))
	case "enable", "disable", "remove":
	default:
		return rejected(ErrInvalidReviewOrder, "unknown action")
	}
	_, err := c.run(ctx, "gc bulletfarm order "+action, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) {
		message := strings.TrimSpace(exit.Stderr)
		if strings.Contains(message, "order:") || strings.Contains(message, ".toml:") {
			return refused(ErrInvalidReviewOrder, "Could not "+action+" the automation", "gc bulletfarm order "+action, exit)
		}
	}
	return err
}
