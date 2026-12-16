package store

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

var ErrUsageGroup = errors.New("choose day, track, role, model, effort, run or unit; unit requires a run")

// ErrUsageRange says a date range is not two UTC days in order.
var ErrUsageRange = errors.New("give from and to as UTC days (YYYY-MM-DD), from not after to")

// ErrUsageEffort says an effort filter is not a level name.
var ErrUsageEffort = errors.New("give effort as a level such as low, medium, high, xhigh or max, or unrecorded")

var effortLevel = regexp.MustCompile(`^[a-z][a-z0-9_-]{0,31}$`)

// EffortLevel reports whether a recorded reasoning effort is a level name
// Guzzoline keeps and filters by.
func EffortLevel(level string) bool { return effortLevel.MatchString(level) }

// UsageFilter narrows usage to one run, to a range of UTC days, both
// inclusive, and to one recorded reasoning effort. Effort UnrecordedEffort
// selects responses whose transcript recorded no effort.
type UsageFilter struct {
	Run, From, To, Effort string
}

// UnrecordedEffort is the effort filter for responses recorded without one.
const UnrecordedEffort = "unrecorded"

func (f UsageFilter) valid() bool {
	day := func(v string) bool {
		if v == "" {
			return true
		}
		_, err := time.Parse(time.DateOnly, v)
		return err == nil
	}
	return day(f.From) && day(f.To) && (f.From == "" || f.To == "" || f.From <= f.To)
}

// A Code Review run is its review bead. Runs can acquire a review record after
// the usage was collected; Code Review roles identify reviews in flight,
// including sessions awaiting assignment.
const witnessRuns = `witness(run) AS (
	SELECT id FROM reviews
	UNION SELECT run_id FROM token_usage WHERE run_id<>'' AND (role GLOB 'review-*' OR role GLOB 'reviewer*')
)`

// CityAgentsTrack is the track of the city's own agents, such as gc's
// maintenance agent bd.dog: they work for no run and no rig. Their role is
// their pack-qualified name, the only roles with a dot.
const CityAgentsTrack = "City agents"

func cityAgentRole(role string) bool { return strings.Contains(role, ".") }

const usageTracks = `, ` + witnessRuns + `, classified AS (
	SELECT p.*, CASE WHEN role IN ('qa-planner','manual-qa') THEN 'Manual QA'
		WHEN w.run IS NOT NULL OR role GLOB 'review-*' OR role GLOB 'reviewer*' THEN 'Code Review'
		WHEN role IN ('architect','design-reviewer','backend','frontend','fullstack','implementer','integrator','security','solo','tester') OR run_id IN (SELECT id FROM runs) THEN 'Pipeline'
		WHEN role GLOB '*.*' THEN '` + CityAgentsTrack + `'
		ELSE 'Unattributed' END track
	FROM priced p LEFT JOIN witness w ON w.run=p.run_id
)`

func (s *Store) Usage(ctx context.Context, group string, f UsageFilter, prices []apigen.ModelPrice) ([]apigen.UsageGroup, error) {
	if !f.valid() {
		return nil, ErrUsageRange
	}
	if f.Effort != "" && !EffortLevel(f.Effort) {
		return nil, ErrUsageEffort
	}
	run := f.Run
	key, label, track := "", "k", "''"
	// Role and unit groups list a session's out-of-claim responses (its
	// session overhead) apart from the claimed work of the same key.
	overhead := "0"
	// Run groups list the city's own agents apart from usage whose run is not
	// known: both have an empty key.
	city := "0"
	order := "tokens DESC, k, ov"
	switch group {
	case "day":
		key, order = "date(u.occurred_at)", "k, ov"
	case "track":
		key = "u.track"
	case "role":
		key, overhead = "u.role", "u.overhead<>0"
	case "model":
		key = "u.model"
	case "effort":
		key = "u.effort"
		label = "CASE WHEN k='' THEN 'Not recorded' ELSE k END"
	case "run":
		key, track, order = "u.run_id", "min(u.track)", "cost DESC NULLS LAST, tokens DESC, k, ov"
		city = "u.run_id='' AND u.track='" + CityAgentsTrack + "'"
		label = `CASE WHEN city THEN '` + CityAgentsTrack + `' ELSE coalesce((SELECT nullif(repository,'')||' #'||change_number FROM reviews WHERE id=k AND k<>''), (SELECT nullif(title,'') FROM runs WHERE id=k), k) END`
	case "unit":
		if run == "" {
			return nil, ErrUsageGroup
		}
		key, track, order, overhead = "u.unit_id", "min(u.track)", "cost DESC NULLS LAST, tokens DESC, k, ov", "u.overhead<>0"
		label = `coalesce((SELECT nullif(step_ref,'') FROM units WHERE id=k), k)`
	default:
		return nil, ErrUsageGroup
	}
	rates, err := json.Marshal(prices)
	if err != nil {
		return nil, err
	}
	var where []string
	args := []any{string(rates)}
	if run != "" {
		where = append(where, "u.run_id=?")
		args = append(args, run)
	}
	// occurred_at is an RFC 3339 time or a bare day, so whole days compare as text.
	if f.Effort != "" {
		effort := f.Effort
		if effort == UnrecordedEffort {
			effort = ""
		}
		where = append(where, "u.effort=?")
		args = append(args, effort)
	}
	if f.From != "" {
		where = append(where, "u.occurred_at>=?")
		args = append(args, f.From)
	}
	if f.To != "" {
		where = append(where, "u.occurred_at<date(?,'+1 day')")
		args = append(args, f.To)
	}
	filter := ""
	if len(where) > 0 {
		filter = " WHERE " + strings.Join(where, " AND ")
	}
	// key, track, city, label and order above are selected exclusively from fixed expressions.
	q := pricedUsage + usageTracks + `, grouped AS (
		SELECT coalesce(` + key + `,'') k, ` + overhead + ` ov, ` + city + ` city, ` + track + ` track, sum(u.tokens) tokens, sum(input_tokens) input,
		sum(output_tokens) output, sum(cache_read_tokens) cache_read, sum(cache_write_tokens) cache_write,
		` + completeCost + ` cost, count(u.id)-count(u.amount) unpriced FROM classified u` + filter + ` GROUP BY k, ov, city
	)
	SELECT k, ` + label + `, ov, track, tokens, input, output, cache_read, cache_write, cost, unpriced FROM grouped ORDER BY ` + order
	rows, err := s.DB.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	groups := []apigen.UsageGroup{}
	for rows.Next() {
		var g apigen.UsageGroup
		if err := rows.Scan(&g.Key, &g.Label, &g.SessionOverhead, &g.Track, &g.Tokens, &g.Input, &g.Output, &g.CacheRead, &g.CacheWrite, &g.CostMicrousd, &g.Unpriced); err != nil {
			return nil, err
		}
		if g.Label == "" {
			g.Label = "Unattributed"
		}
		groups = append(groups, g)
	}
	return groups, rows.Err()
}
