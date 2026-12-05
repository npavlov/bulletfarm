# Guzzoline usage accounting

The control center imports usage only from Bullet Farm sessions identified by
Gas City. It does not scan a user's personal Claude Code or Codex history.
Transcript text, prompts and tool output are not stored. SQLite retains derived
response counters and claimed-attempt timing so re-imports are idempotent and a
missing transcript does not erase earlier observations.

## Harness observations

- **Claude Code** uses each assistant response's model and input, output,
  cache-read and cache-write counters. Synthetic messages are excluded.
- **Codex** prefers `token_usage_record` events, keyed by response ID. These are
  per-API-response observations and include requests such as automatic
  compaction that cumulative turn totals may omit. Older rollouts without those
  records use `last_token_usage` from each `token_count` event. Cumulative
  `total_token_usage` is never added to the report. Plain and zstd-compressed
  rollout JSONL are supported.

Codex input includes cached input, so the collector separates it into uncached
input and cache-read buckets. Cache-write input is retained when the rollout
provides it. A partial final JSON line from an active writer is left for the
next import. Other malformed records and impossible counters are reported as
collection errors rather than silently changed.

## Attribution and attempts

A response is assigned only when exactly one claimed iteration in that gc
session covers its timestamp. The claim supplies run, unit, attempt and tier;
the session template supplies the role and the response supplies the model.
Ambiguous, out-of-claim and unknown-run usage remains in the unattributed
bucket. It is never discarded or assigned speculatively.

The claim bead ID distinguishes retries in a pooled session. Attempts are
stored even when no response was observed, allowing reports to distinguish
missing telemetry from zero measured tokens. Replaying a transcript updates the
same session/source row and can add late-arriving attribution without resetting
known fields.

## Formula and handoff reports

`bulletfarm tokens report` shows executions grouped by formula. Add a run ID to
see its attempts, roles, models, units and token categories. The same contract
backs the Guzzoline formula panel and the `get_usage_report` MCP tool.

Agent token and cost totals combine into the execution total, and executions
combine into the formula total. Run elapsed time uses the run's own start and
finish, so concurrent or nested unit durations are not added as run wall time.
Missing run timestamps, responses, prices and claim endpoints are explicit.

Handoff waiting is measured from claim to the first model response. It is an
observable mixture of queueing, session startup and context preparation.
Execution time is measured from that first response to claim close. Neither is
available when its required endpoints are missing. Input tokens are not a valid
measure of context rereading, so Bullet Farm does not convert them into a
handoff-token or monetary-cost estimate.

Model prices remain editable per city and are applied at read time. A configured
zero rate is a known free price; an absent rate makes the affected group's cost
unpriced. Rounding happens per displayed agent group and those amounts combine
into execution and formula totals, preserving reconciliation.
