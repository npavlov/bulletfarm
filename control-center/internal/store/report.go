package store

import (
	"context"
	"database/sql"
	"errors"
	"math/big"
	"sort"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

var ErrUsageRun = errors.New("formula execution not found")

const HandoffMethod = "Handoff waiting is the observable interval from claim to first model response; it includes queueing, session startup and context preparation. Execution is first response to claim close. Input tokens are reported as usage, not used as a context-reread or handoff-cost proxy."

type usageRow struct {
	id                                                  int64
	session, source, run, unit, role, harness, provider string
	model, tier, attempt                                string
	input, output, cacheRead, cacheWrite, legacyCost    int64
	occurred                                            time.Time
}

type attemptRow struct {
	id, session, run, unit, role, tier string
	claimed, closed                    time.Time
	hasClosed                          bool
}

type runRow struct {
	id, formula, title string
	started, finished  string
	records            []usageRow
	attempts           []attemptRow
}

type priceRate [4]*big.Rat

type usageAggregate struct {
	usage apigen.UsageSummary
	cost  big.Rat
}

func (a *usageAggregate) add(row usageRow, prices map[string]priceRate) {
	a.usage.Observations++
	a.usage.Input += row.input
	a.usage.Output += row.output
	a.usage.CacheRead += row.cacheRead
	a.usage.CacheWrite += row.cacheWrite
	a.usage.Tokens += row.input + row.output + row.cacheRead + row.cacheWrite
	if rate, ok := prices[row.model]; ok {
		for i, count := range []int64{row.input, row.output, row.cacheRead, row.cacheWrite} {
			term := new(big.Rat).Mul(rate[i], new(big.Rat).SetInt64(count))
			a.cost.Add(&a.cost, term)
		}
	} else if row.legacyCost > 0 {
		a.cost.Add(&a.cost, new(big.Rat).SetInt64(row.legacyCost))
	} else {
		a.usage.Unpriced++
	}
}

func (a *usageAggregate) finish() apigen.UsageSummary {
	out := a.usage
	if out.Unpriced > 0 {
		out.CostMicrousd = nil
		return out
	}
	// Round once per displayed group, as the existing spend report does.
	// Rates and counts are nonnegative, so adding denominator/2 implements
	// nearest microdollar with halves rounded up.
	numerator := new(big.Int).Set(a.cost.Num())
	denominator := new(big.Int).Set(a.cost.Denom())
	numerator.Mul(numerator, big.NewInt(2))
	numerator.Add(numerator, denominator)
	numerator.Quo(numerator, new(big.Int).Mul(denominator, big.NewInt(2)))
	value := numerator.Int64()
	out.CostMicrousd = &value
	return out
}

func combineUsage(dst *apigen.UsageSummary, part apigen.UsageSummary, costKnown *bool) {
	dst.Observations += part.Observations
	dst.Tokens += part.Tokens
	dst.Input += part.Input
	dst.Output += part.Output
	dst.CacheRead += part.CacheRead
	dst.CacheWrite += part.CacheWrite
	dst.Unpriced += part.Unpriced
	if part.CostMicrousd == nil {
		*costKnown = false
	} else if *costKnown {
		value := int64(0)
		if dst.CostMicrousd != nil {
			value = *dst.CostMicrousd
		}
		value += *part.CostMicrousd
		dst.CostMicrousd = &value
	}
	if !*costKnown {
		dst.CostMicrousd = nil
	}
}

// UsageReport builds formula totals from individual executions, and execution
// totals from attempt/model rows. Each token_usage row is visited once per
// level, so retries and nested units cannot hide or duplicate observations.
func (s *Store) UsageReport(ctx context.Context, selected string, prices []apigen.ModelPrice) (apigen.UsageReport, error) {
	report := apigen.UsageReport{Formulas: []apigen.FormulaUsage{}, HandoffMethod: HandoffMethod}
	runs, err := s.reportRuns(ctx)
	if err != nil {
		return report, err
	}
	if selected != "" {
		if _, ok := runs[selected]; !ok {
			return report, ErrUsageRun
		}
	}
	records, err := s.reportUsage(ctx)
	if err != nil {
		return report, err
	}
	rates := reportPrices(prices)
	unattributed := &usageAggregate{}
	for _, row := range records {
		if run, ok := runs[row.run]; ok {
			run.records = append(run.records, row)
		} else {
			unattributed.add(row, rates)
		}
	}
	report.Unattributed = unattributed.finish()
	attempts, err := s.reportAttempts(ctx)
	if err != nil {
		return report, err
	}
	for _, attempt := range attempts {
		if run, ok := runs[attempt.run]; ok {
			run.attempts = append(run.attempts, attempt)
		}
	}

	formulas := map[string]*apigen.FormulaUsage{}
	costKnown := map[string]bool{}
	for _, run := range runs {
		formula := run.formula
		group := formulas[formula]
		if group == nil {
			group = &apigen.FormulaUsage{Formula: formula, Executions: []apigen.FormulaExecution{}}
			formulas[formula] = group
			costKnown[formula] = true
		}
		group.Runs++
		group.Executions = append(group.Executions, apigen.FormulaExecution{RunId: run.id, Title: run.title, StartedAt: run.started})
		execution := buildExecution(run, rates)
		if execution.Usage.Observations > 0 {
			group.MeasuredRuns++
		}
		known := costKnown[formula]
		combineUsage(&group.Usage, execution.Usage, &known)
		costKnown[formula] = known
		if execution.ElapsedSeconds == nil {
			group.UnmeasuredElapsedRuns++
		} else {
			group.ElapsedSeconds += *execution.ElapsedSeconds
		}
		group.HandoffWaitSeconds += execution.HandoffWaitSeconds
		group.UnmeasuredHandoffs += execution.UnmeasuredHandoffs
		group.ExecutionSeconds += execution.ExecutionSeconds
		group.UnmeasuredExecutions += execution.UnmeasuredExecutions
		if selected == run.id {
			copy := execution
			report.Execution = &copy
		}
	}
	for _, formula := range formulas {
		formula.MissingTelemetryRuns = formula.Runs - formula.MeasuredRuns
		sort.Slice(formula.Executions, func(i, j int) bool {
			a, b := formula.Executions[i], formula.Executions[j]
			if a.StartedAt != b.StartedAt {
				return a.StartedAt < b.StartedAt
			}
			return a.RunId < b.RunId
		})
		report.Formulas = append(report.Formulas, *formula)
	}
	sort.Slice(report.Formulas, func(i, j int) bool { return report.Formulas[i].Formula < report.Formulas[j].Formula })
	return report, nil
}

func (s *Store) reportRuns(ctx context.Context) (map[string]*runRow, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id,formula,title,started_at,finished_at FROM runs
		UNION ALL
		SELECT coalesce(nullif(convoy_id,''),id),'Code Review',repository||' #'||change_number,'',reviewed_at
		FROM reviews ORDER BY 1`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	runs := map[string]*runRow{}
	for rows.Next() {
		var run runRow
		var started, finished sql.NullString
		if err := rows.Scan(&run.id, &run.formula, &run.title, &started, &finished); err != nil {
			return nil, err
		}
		run.started, run.finished = started.String, finished.String
		runs[run.id] = &run
	}
	return runs, rows.Err()
}

func (s *Store) reportUsage(ctx context.Context) ([]usageRow, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id,session_id,source_ref,run_id,unit_id,role,harness,provider,model,tier,attempt_id,
		input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,cost_microusd,occurred_at FROM token_usage ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var records []usageRow
	for rows.Next() {
		var row usageRow
		var occurred string
		if err := rows.Scan(&row.id, &row.session, &row.source, &row.run, &row.unit, &row.role, &row.harness, &row.provider,
			&row.model, &row.tier, &row.attempt, &row.input, &row.output, &row.cacheRead, &row.cacheWrite, &row.legacyCost, &occurred); err != nil {
			return nil, err
		}
		row.occurred, err = time.Parse(time.RFC3339Nano, occurred)
		if err != nil {
			return nil, err
		}
		records = append(records, row)
	}
	return records, rows.Err()
}

func (s *Store) reportAttempts(ctx context.Context) ([]attemptRow, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id,session_id,run_id,unit_id,role,tier,claimed_at,closed_at FROM usage_attempts ORDER BY claimed_at,id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var attempts []attemptRow
	for rows.Next() {
		var attempt attemptRow
		var claimed string
		var closed sql.NullString
		if err := rows.Scan(&attempt.id, &attempt.session, &attempt.run, &attempt.unit, &attempt.role, &attempt.tier, &claimed, &closed); err != nil {
			return nil, err
		}
		attempt.claimed, err = time.Parse(time.RFC3339Nano, claimed)
		if err != nil {
			return nil, err
		}
		attempt.closed, err = time.Parse(time.RFC3339Nano, closed.String)
		if closed.Valid && err != nil {
			return nil, err
		}
		attempt.hasClosed = closed.Valid && closed.String != ""
		attempts = append(attempts, attempt)
	}
	return attempts, rows.Err()
}

func reportPrices(prices []apigen.ModelPrice) map[string]priceRate {
	out := make(map[string]priceRate, len(prices))
	for _, price := range prices {
		var rate priceRate
		valid := true
		for i, raw := range []string{price.Input, price.Output, price.CacheRead, price.CacheWrite} {
			value, ok := new(big.Rat).SetString(raw)
			if !ok || value.Sign() < 0 {
				valid = false
				break
			}
			rate[i] = value
		}
		if valid {
			out[price.Model] = rate
		}
	}
	return out
}

type agentKey struct {
	attempt, session, unit, role, harness, provider, model, tier string
}

type agentBuild struct {
	key       agentKey
	aggregate usageAggregate
	first     time.Time
	last      time.Time
}

type attemptWindow struct {
	first, last time.Time
	hasUsage    bool
}

func buildExecution(run *runRow, prices map[string]priceRate) apigen.ExecutionUsage {
	execution := apigen.ExecutionUsage{RunId: run.id, Formula: run.formula, Title: run.title,
		StartedAt: run.started, FinishedAt: run.finished, Agents: []apigen.AgentUsage{}}
	execution.ElapsedSeconds = durationBetween(run.started, run.finished)
	attemptByID := make(map[string]attemptRow, len(run.attempts))
	windows := map[string]attemptWindow{}
	agents := map[string]*agentBuild{}
	legacyWindows := map[string]attemptWindow{}
	for _, attempt := range run.attempts {
		attemptByID[attempt.id] = attempt
	}
	for _, row := range run.records {
		key := agentKey{attempt: row.attempt, session: row.session, unit: row.unit, role: row.role,
			harness: row.harness, provider: row.provider, model: row.model, tier: row.tier}
		agent := agents[agentMapKey(key)]
		if agent == nil {
			agent = &agentBuild{key: key}
			agents[agentMapKey(key)] = agent
		}
		agent.aggregate.add(row, prices)
		agent.first, agent.last = extendWindow(agent.first, agent.last, row.occurred)
		if row.attempt != "" {
			window := windows[row.attempt]
			window.first, window.last = extendWindow(window.first, window.last, row.occurred)
			window.hasUsage = true
			windows[row.attempt] = window
		} else {
			legacy := row.session + "\x00" + row.unit + "\x00" + row.role
			window := legacyWindows[legacy]
			window.first, window.last = extendWindow(window.first, window.last, row.occurred)
			window.hasUsage = true
			legacyWindows[legacy] = window
		}
	}
	for _, attempt := range run.attempts {
		if windows[attempt.id].hasUsage {
			continue
		}
		key := agentKey{attempt: attempt.id, session: attempt.session, unit: attempt.unit, role: attempt.role, tier: attempt.tier}
		agents[agentMapKey(key)] = &agentBuild{key: key}
	}

	keys := make([]string, 0, len(agents))
	for key := range agents {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	costKnown := true
	for _, key := range keys {
		build := agents[key]
		attempt, hasAttempt := attemptByID[build.key.attempt]
		window := windows[build.key.attempt]
		first, last := build.first, build.last
		if hasAttempt {
			first, last = window.first, window.last
		}
		agent := apigen.AgentUsage{AttemptId: build.key.attempt, SessionId: build.key.session, UnitId: build.key.unit,
			Role: build.key.role, Harness: build.key.harness, Provider: build.key.provider, Model: build.key.model,
			Tier: build.key.tier, TelemetryStatus: apigen.TelemetryMeasured, Usage: build.aggregate.finish()}
		if agent.Usage.Observations == 0 {
			agent.TelemetryStatus = apigen.TelemetryMissing
		}
		if hasAttempt {
			agent.ClaimedAt = formatReportTime(attempt.claimed)
			if attempt.hasClosed {
				agent.ClosedAt = formatReportTime(attempt.closed)
			}
		}
		if window.hasUsage || (!hasAttempt && build.aggregate.usage.Observations > 0) {
			agent.FirstUsageAt = formatReportTime(first)
			agent.LastUsageAt = formatReportTime(last)
		}
		if hasAttempt && window.hasUsage && !window.first.Before(attempt.claimed) {
			agent.HandoffWaitSeconds = secondsPointer(window.first.Sub(attempt.claimed))
		}
		if hasAttempt && window.hasUsage && attempt.hasClosed && !attempt.closed.Before(window.first) {
			agent.ExecutionSeconds = secondsPointer(attempt.closed.Sub(window.first))
		}
		execution.Agents = append(execution.Agents, agent)
		combineUsage(&execution.Usage, agent.Usage, &costKnown)
	}

	// Count timing gaps once per attempt, not once per model row.
	for _, attempt := range run.attempts {
		window := windows[attempt.id]
		if !window.hasUsage || window.first.Before(attempt.claimed) {
			execution.UnmeasuredHandoffs++
		} else {
			execution.HandoffWaitSeconds += int64(window.first.Sub(attempt.claimed) / time.Second)
		}
		if !window.hasUsage || !attempt.hasClosed || attempt.closed.Before(window.first) {
			execution.UnmeasuredExecutions++
		} else {
			execution.ExecutionSeconds += int64(attempt.closed.Sub(window.first) / time.Second)
		}
	}
	execution.UnmeasuredHandoffs += int64(len(legacyWindows))
	execution.UnmeasuredExecutions += int64(len(legacyWindows))
	sort.SliceStable(execution.Agents, func(i, j int) bool {
		a, b := execution.Agents[i], execution.Agents[j]
		if a.ClaimedAt != b.ClaimedAt {
			return a.ClaimedAt < b.ClaimedAt
		}
		if a.AttemptId != b.AttemptId {
			return a.AttemptId < b.AttemptId
		}
		return a.Model < b.Model
	})
	return execution
}

func agentMapKey(key agentKey) string {
	return key.attempt + "\x00" + key.session + "\x00" + key.unit + "\x00" + key.role + "\x00" + key.harness + "\x00" + key.provider + "\x00" + key.model + "\x00" + key.tier
}

func extendWindow(first, last, value time.Time) (time.Time, time.Time) {
	if first.IsZero() || value.Before(first) {
		first = value
	}
	if last.IsZero() || value.After(last) {
		last = value
	}
	return first, last
}

func durationBetween(start, end string) *int64 {
	from, err1 := time.Parse(time.RFC3339Nano, start)
	to, err2 := time.Parse(time.RFC3339Nano, end)
	if err1 != nil || err2 != nil || to.Before(from) {
		return nil
	}
	return secondsPointer(to.Sub(from))
}

func secondsPointer(duration time.Duration) *int64 {
	seconds := int64(duration / time.Second)
	return &seconds
}

func formatReportTime(value time.Time) string {
	if value.IsZero() {
		return ""
	}
	return value.UTC().Format(time.RFC3339Nano)
}
