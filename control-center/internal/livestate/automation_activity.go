package livestate

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// An automation's activity is read from the rig's beads, never stored: a
// Code Review automation's runs are its review intakes (bf.order_name), an
// AI Manual QA automation's runs are the QA convoys it started (bf.qa_order).

// AutomationRuns returns every run the automations of one kind ("review" or
// "qa") started, grouped by automation name, newest first.
func (c *Client) AutomationRuns(ctx context.Context, kind string) (map[string][]apigen.AutomationRun, error) {
	key := "bf.order_name"
	filters := []string{"--has-metadata-key", key}
	if kind == "qa" {
		key = "bf.qa_order"
		filters = []string{"--type", "convoy", "--has-metadata-key", key}
	} else if kind != "review" {
		return nil, fmt.Errorf("unknown automation kind %q", kind)
	}
	rows, err := c.runBeads(ctx, filters...)
	if err != nil {
		return nil, err
	}
	if kind == "review" {
		intakes := make([]*runBead, 0, len(rows))
		for i := range rows {
			intakes = append(intakes, &rows[i])
		}
		if err := c.settleReviews(ctx, intakes); err != nil {
			return nil, err
		}
	}
	runs := map[string][]apigen.AutomationRun{}
	for _, row := range rows {
		name := row.Meta[key]
		if name == "" {
			continue
		}
		run, ok := automationRun(kind, row)
		if ok {
			runs[name] = append(runs[name], run)
		}
	}
	for _, list := range runs {
		sort.SliceStable(list, func(i, j int) bool {
			a, b := activityAt(list[i]), activityAt(list[j])
			if !a.Equal(b) {
				return a.After(b)
			}
			return list[i].Id > list[j].Id
		})
	}
	return runs, nil
}

// LastActivity is the most recent run's time, outcome and id, for the Rules table.
func LastActivity(runs []apigen.AutomationRun) (*time.Time, apigen.AutomationOutcome, string) {
	if len(runs) == 0 {
		return nil, "", ""
	}
	at := activityAt(runs[0])
	return &at, runs[0].Outcome, runs[0].Id
}

func activityAt(run apigen.AutomationRun) time.Time {
	if run.FinishedAt != nil {
		return *run.FinishedAt
	}
	return run.StartedAt
}

func automationRun(kind string, row runBead) (apigen.AutomationRun, bool) {
	started, ok := beadTime(row.Created)
	if !ok {
		return apigen.AutomationRun{}, false
	}
	run := apigen.AutomationRun{Id: row.ID, StartedAt: started}
	m := row.Meta
	if kind == "review" {
		run.ChangeNumber, _ = strconv.Atoi(m["bf.change_number"])
		run.ChangeUrl = reviewChangeURL(m)
		run.Outcome = apigen.AutomationOutcomeRunning
		if row.Status == "closed" || m["bf.review_outcome"] != "" {
			switch m["bf.review_outcome"] {
			case "pass":
				run.Outcome = apigen.AutomationOutcomePassed
			case "cancel", "canceled":
				run.Outcome = apigen.AutomationOutcomeCanceled
			default:
				run.Outcome = apigen.AutomationOutcomeFailed
			}
			run.FinishedAt = firstTime(m["bf.review_finished_at"], row.Closed)
		}
		return run, true
	}
	run.ChangeNumber, _ = strconv.Atoi(m["bf.qa_change_number"])
	run.ChangeUrl = m["bf.qa_change_url"]
	run.Summary = m["bf.qa_message"]
	switch m["bf.qa_state"] {
	case "done":
		run.Outcome = apigen.AutomationOutcomeFinished
	case "blocked":
		run.Outcome = apigen.AutomationOutcomeBlocked
	case "aborted":
		run.Outcome = apigen.AutomationOutcomeCanceled
	default:
		run.Outcome = apigen.AutomationOutcomeRunning
	}
	if row.Status == "closed" {
		run.FinishedAt = firstTime(row.Closed)
		if run.Outcome == apigen.AutomationOutcomeRunning {
			run.Outcome = apigen.AutomationOutcomeCanceled
		}
	}
	return run, true
}

func beadTime(value string) (time.Time, bool) {
	t, err := time.Parse(time.RFC3339Nano, value)
	return t.UTC(), err == nil
}

func firstTime(values ...string) *time.Time {
	for _, value := range values {
		if t, ok := beadTime(value); ok {
			return &t
		}
	}
	return nil
}

// ErrUnknownOrder says the named automation has no order file.
var ErrUnknownOrder = errors.New("unknown automation")

// SweepOrder runs one sweep of a Code Review or AI Manual QA automation now,
// through the same pack verb gc runs on the automation's interval.
func (c *Client) SweepOrder(ctx context.Context, kind, name string) (apigen.OrderSweepResult, error) {
	var result apigen.OrderSweepResult
	verb, pattern, invalid := "review-sweep", reviewName, ErrInvalidReviewOrder
	if kind == "qa" {
		verb, pattern, invalid = "qa-sweep", qaName, ErrInvalidQaOrder
	}
	if !pattern.MatchString(name) {
		return result, rejectedf(invalid, "expected a %s- name with lowercase letters, digits or hyphens", strings.TrimSuffix(verb, "-sweep"))
	}
	// A sweep reads the forge and cooks one workflow per change it starts.
	ctx = gcexec.WithTimeout(ctx, 5*time.Minute)
	op := "gc bulletfarm " + verb
	err := c.runJSON(ctx, op, &result, "bulletfarm", verb, name, "--json")
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && strings.Contains(exit.Stderr, "No such file") {
		return result, rejectedf(ErrUnknownOrder, "no automation named %s", name)
	}
	// Exit 2 with the verb's own refusal names a setting to fix, such as a
	// rig that is not bound: the operator's to fix, not a Gas City failure.
	if errors.As(err, &exit) && exit.ExitCode == 2 && packRefusal(exit.Stderr, verb) {
		return result, refused(invalid, "Could not run the automation", op, exit)
	}
	if err == nil && (!result.Status.Valid() || result.Order != name || result.Runs == nil) {
		return result, asUpstream(op, errors.New("incomplete sweep result"))
	}
	return result, err
}
