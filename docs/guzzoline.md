# Guzzoline usage accounting

The control center imports usage only from sessions identified by Gas City:
those of Bullet Farm's agents and of the [city's own agents](#city-agents). It does not scan a user's personal Claude Code or Codex history.
Transcript text, prompts and tool output are not stored. SQLite retains derived
response counters and claimed-attempt timing so re-imports are idempotent and a
missing transcript does not erase earlier observations.

## Sessions and transcripts

The importer runs when the control center starts and then every minute. It
covers every Bullet Farm session in the city, open or closed: `gc session list`
names the open ones, and the session beads in the city store
(`gc bd list --type session`) also keep the provider, session key and work
directory of sessions that have ended. Pool sessions usually close as soon as
their work is done, so closed sessions are the common case. gc 1.5.1 answers
`gc session list --json` without an `ok` field; only an explicit
`{"ok":false}`, an answer without a `sessions` list or a failed command is
reported as an import failure.

A Claude session's transcript is `<key>.jsonl` in its project directory under
`~/.claude/projects` (or `$CLAUDE_CONFIG_DIR/projects`). Claude names that
directory after the work directory with every character other than a letter
or digit replaced by `-`; gc 1.5.1 replaces only `/` and `.`, so
`gc session logs` cannot find a transcript whose rig path contains a space.
The collector therefore looks the key up itself, accepting a unique
`<key>.jsonl` in another project directory, and asks `gc session logs` when
there is no key or the lookup misses (Codex sessions always go through gc).

Once a closed session has been imported with its claims, the transcript's
size and modification time are recorded and an unchanged transcript is not
read again. A later change is re-read; a transcript deleted afterwards keeps
its recorded usage. Resetting derived history forgets these markers, so the
next import reads every transcript still on disk again. To backfill usage
that an older control center missed, restart it: the first import reads every
session the city still records. An attempt whose formula or run must be read
from its claim again is filled from the claims alone, and its recorded usage
moves with it, so that backfill needs no transcript.

## Harness observations

- **Claude Code** uses each assistant response's model and input, output,
  cache-read and cache-write counters. Synthetic messages are excluded. The
  response's reasoning effort is the `effort` Claude Code writes on the
  assistant record, else the `output_config.effort` of the request record
  before it.
- **Codex** prefers `token_usage_record` events, keyed by response ID. These are
  per-API-response observations and include requests such as automatic
  compaction that cumulative turn totals may omit. Older rollouts without those
  records use `last_token_usage` from each `token_count` event. Cumulative
  `total_token_usage` is never added to the report. Plain and zstd-compressed
  rollout JSONL are supported. A response's model and reasoning effort are
  those of the latest `turn_context` (`effort`, or `reasoning_effort` in
  older rollouts); a turn that records no effort leaves its responses
  without one rather than carrying the previous turn's.

Codex input includes cached input, so the collector separates it into uncached
input and cache-read buckets. Cache-write input is retained when the rollout
provides it. A partial final JSON line from an active writer is left for the
next import. Other malformed records and impossible counters are reported as
collection errors rather than silently changed.

## Reasoning effort

Each response keeps the reasoning effort its harness recorded next to its
model (`token_usage.effort`): a level such as `low`, `medium`, `high`,
`xhigh` or `max`, or empty when the transcript recorded none. The effort a
tier or role is configured with (`docs/decisions/providers.md`, "Reasoning
effort") is what a session is launched with; the recorded effort is what was
actually sent. Spend can be grouped by effort (`group=effort`, "Not
recorded" for responses without one) and limited to one (`effort=<level>`,
or `effort=unrecorded`) in the panel, `bulletfarm usage` and `get_usage`. The
formula report splits an attempt's row by model and effort.

The control center upgrade that added the column marks every transcript
already imported as changed, so the next import reads each transcript still
on disk once more and fills the effort of the responses it recorded earlier.
Usage whose transcript is gone keeps no effort.

### Agent sessions

The Agents list and session detail (and `bulletfarm agents`, `list_agents`,
`get_agent`) show the model and effort each session runs with, and where
each was read (`modelSource`, `effortSource`):

- `recorded`: the model and the effort of the session's latest imported
  response that names one. The import runs every minute, so a session
  shows its configured values until its first response is imported.
- `configured`: read from the command gc launched the session with (the
  session bead's `command`): Claude Code's `--model` and `--effort`, Codex's
  `--model` and `-c model_reasoning_effort=`, the last value of each flag
  winning, as the CLIs do.

`bulletfarm agents` reads the recorded values from the control center's
database, read-only, when it exists and is current; otherwise it shows the
configured values only.

## Attribution and attempts

A response is assigned only when exactly one claimed iteration in that gc
session covers its timestamp. The claim supplies run, unit, attempt and tier,
and its workflow root supplies the formula (`gc.formula_name`); the session
template supplies the role and the response supplies the model. A claim that
names a run is gc's record that the run exists, so an active run's usage is
reported before the run reaches the history. Ambiguous usage, and usage
naming a run that no claim, active run or history knows, remains in the
unattributed bucket. It is never discarded or assigned speculatively.

## City agents

A city can have agents of its own, next to the rigs' Bullet Farm agents: gc's
packs bring a maintenance agent, `bd.dog`. They work for no rig and no run, so
their usage is never attributed to one. It is imported all the same and shown
as its own line: **City agents** by track and by run, the agent's whole name
(`bd.dog`) by role, and `cityAgents` beside `unattributed` in the formula
report. It counts in the day's budget. Sessions a person opens in the city on a
plain provider (`claude`) are theirs and are not read.

A new city starts no such session while it is idle
([orders every city runs](orders.md#orders-every-city-runs)).

## Session overhead

A pooled session answers outside its claim too: it starts a few seconds
before `gc.claimed_at`, and it answers a closing turn after the claimed step
has closed. When the session claimed exactly one step in its whole life,
those responses belong to that claim's run, unit and role, with its tier, and
are recorded as that run and role's **session overhead**: they name the
claim's attempt and carry a flag (`token_usage.overhead`), so they move with
the attempt when its run is read again. A session that claimed two or more
steps, or whose one claim names no run, leaves its out-of-claim responses
unattributed, since they cannot be placed without guessing.

A session is decided once it has ended and its final import read every claim
gc holds for it; a live session's out-of-claim responses stay unattributed
until then. The decision runs over every ended session at each import, so
usage an older control center left unattributed moves at the next import
without its transcript being read again.

Session overhead counts in the run's total, its budget and every grouping
that includes the run. Groupings by role or unit, and a run's attempts in the
formula report, show it as its own line next to the claimed work
(`sessionOverhead` in the API and MCP; "session overhead" in the panel and
"(session overhead)" in `bulletfarm usage`). It has no claim timing, so it
neither measures a handoff or an execution nor counts as an unmeasured one.

A Code Review run is its review bead, the ID the panel, CLI and MCP show.
Every review step names it in `bf.review_id`, and the importer attributes the
step's usage to it; the step's `bf.run_id` names the convoy gc cooked the
review workflow from, which is not a run. The unit is the lane (`correctness`,
`security`, ...) or phase (`triage`, `final`, `publish`), the role is the
reviewer's session template. A review step's token budget meters the same
review run. Usage an older control center recorded under the convoy moves to
the review when the control center upgrades: from the review history at once,
and from the steps' claims at the next import for reviews not in the history
yet.

The claim bead ID distinguishes retries in a pooled session. Attempts are
stored even when no response was observed, allowing reports to distinguish
missing telemetry from zero measured tokens. Replaying a transcript updates the
same session/source row and can add late-arriving attribution without resetting
known fields.

## Formula and handoff reports

`bulletfarm tokens report` shows executions grouped by formula. Add a run ID to
see its attempts, roles, models, units and token categories. The same contract
backs the Guzzoline formula panel and the `get_usage_report` MCP tool.

A full-flow run executes several formulas: the Architect's design, the
design review, each unit's workflow in a specialist crew and integration.
Each attempt is reported under the formula its claim's workflow ran, so the
run is an execution of each of those formulas; selecting the run lists all
its attempts with their formulas. A specialist crew's convoy belongs to its
run and is not a run of its own. Attempts recorded before formulas were fall
back to the run's formula until the importer reads their claims again.

An attempt that answered at more than one model or effort has one row for
each. Agent token and cost totals combine into the execution total, and executions
combine into the formula total. Run elapsed time uses the run's own start and
finish, so concurrent or nested unit durations are not added as run wall time.
For a run that executed several formulas, each formula's elapsed time runs
from its first claim to its last claim's close.
Missing run timestamps, responses, prices and claim endpoints are explicit.

The first response time (`handoffWaitSeconds`) is measured from claim to the
first model response: session startup and context preparation. It is a small part
of the waiting between agents; [the next section](#where-a-runs-time-went) covers all of it.
Execution time is measured from that first response to claim close. Neither is
available when its required endpoints are missing. Input tokens are not a valid
measure of context rereading, so Bullet Farm does not convert them into a
handoff-token or monetary-cost estimate.

Tokens are shown in two parts: **new tokens** (input, output and cache writes)
and **cache reads**, the context an agent sends again with every request, at a
fraction of the price. Together they are the recorded total (`tokens`,
`cacheReadTokens` of a run).

## Where a run's time went

Once a run or a review has finished, the control center divides its elapsed time
into agent work, gates, waiting for gc, waiting for a person and unknown, for the
run and for each step. The parts of each line add up to its elapsed time. Steps
of parallel units overlap, so in the run's own line each moment counts once: as
agent work if any agent worked, else as a gate, a person, unknown, and waiting
for gc last. The numbers are on the run's Tokens & time tab, under Guzzoline ›
Formulas, in `bulletfarm tokens report RUN` and in `get_usage_report`
(`execution.timing`).

They come from recorded facts only:

- **Agent work**: from an attempt's claim to its close.
- **Gates**: from the start to the end of each gate run. A gate notes both in
  `<city>/.gc/bulletfarm/gate-times/<attempt>.log`. For a gate from before that
  file, the end is its record and the start is the time of its lock file. A gate
  gc cut off ended at the step's timeout.
- **Waiting for a person**: from the clarifying questions to the answers, from a
  passed design review to the approval or a revision (manual mode), from a
  failed step to the resume, from the draft to a rework or update, and from a
  halted gate to the operator's decision on it.
- **Waiting for gc**: the rest of a step's time from when nothing blocked it any
  more (dispatch, session start, picking up a result), and moving between steps.

A missing fact makes its stretch unknown and names the fact. Nothing is
estimated. The timing is worked out within a minute of the finish and kept, since
gc removes old step records; a run that finishes again after a rework is worked
out again.

## Model prices

Bullet Farm ships the prices the vendor publishes, with their address and the day
they were read (`control-center/internal/config/published_prices.json`). It
offers those of the models in the city's `providers.toml` and of models with
recorded usage. They apply only after the operator confirms them, and a confirmed
price keeps its source and date. Rates entered by hand are never replaced without
being picked. They are rates for the vendor's own API at standard speed: a faster
mode, a regional surcharge, a cloud partner or a contract can differ. A model
whose price could not be confirmed, or depends on the length of the prompt, is
named and stays unpriced.

Anthropic charges a one-hour cache write more than a five-minute one. The importer
records how many tokens were written for an hour, and `cacheWrite1h` prices them.
The upgrade that added this reads each transcript still on disk once more. A
response whose transcript is gone, or that did not record the duration, stays
unpriced where the model has that second rate.

Model prices remain editable per city and are applied at read time. A configured
zero rate is a known free price; an absent rate makes the affected group's cost
unpriced. Rounding happens per displayed agent group and those amounts combine
into execution and formula totals, preserving reconciliation.
