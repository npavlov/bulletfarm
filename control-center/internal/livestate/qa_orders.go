package livestate

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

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

// ErrQaVerifyFailed is a dry run the pack could not complete, such as the
// forge refusing the listing; the ActionError's message names the cause.
var ErrQaVerifyFailed = errors.New("QA automation dry run failed")

// VerifyQaOrder is a dry run of a QA automation, saved or given as unsaved
// settings: which open changes its next sweep would start QA on and why it
// skips the rest. The pack verb reads the forge and beads and writes nothing.
func (c *Client) VerifyQaOrder(ctx context.Context, name string, settings *apigen.QaOrderSettings) (apigen.QaOrderVerifyResult, error) {
	var result apigen.QaOrderVerifyResult
	if !qaName.MatchString(name) {
		return result, rejected(ErrInvalidQaOrder, "expected a qa- name with lowercase letters, digits or hyphens")
	}
	args := []string{"bulletfarm", "qa-order", "verify", name}
	if settings != nil {
		if settings.Repository == "" || !settings.Forge.Valid() {
			return result, rejected(ErrInvalidQaOrder, "choose a forge and repository")
		}
		data, err := json.Marshal(settings)
		if err != nil {
			return result, err
		}
		args = append(args, "--settings", string(data))
	}
	args = append(args, "--json")
	// One forge listing, then a beads lookup per change that became ready.
	ctx = gcexec.WithTimeout(ctx, 2*time.Minute)
	const op = "gc bulletfarm qa-order verify"
	const lead = "Could not verify the automation"
	err := c.runJSON(ctx, op, &result, args...)
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && exit.ExitCode == 2 {
		return result, refused(ErrInvalidQaOrder, lead, op, exit)
	}
	if errors.As(err, &exit) && exit.ExitCode == 1 && packRefusal(exit.Stderr, "qa-order") {
		return result, refused(ErrQaVerifyFailed, lead, op, exit)
	}
	if err != nil {
		return result, err
	}
	if result.Order != name || result.Changes == nil {
		return result, asUpstream(op, errors.New("incomplete dry run result"))
	}
	for _, change := range result.Changes {
		if !change.Decision.Valid() || !change.Cause.Valid() {
			return result, asUpstream(op, fmt.Errorf("unknown decision %q (%q) for change #%d", change.Decision, change.Cause, change.Number))
		}
	}
	return result, nil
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
