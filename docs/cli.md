# The `bulletfarm` CLI

`bin/bulletfarm` is the one command for every operator action. Each action is
a **verb**, and each verb is a pack command in `commands/<verb>/`. The same
verb also runs as `gc bulletfarm <verb>`, and both entry points run the same
script. The [operator action table](operator-actions.md) lists the CLI command
for each action in the HTTP API.

```bash
bulletfarm --help                          # the verbs, one line each
bulletfarm preflight --help                # one verb's help
bulletfarm --city ~/cities/main preflight  # run a verb
bulletfarm preflight --json                # machine-readable output
bulletfarm --version                       # the version and the pack directory in use
```

Put it on your `PATH` with a symlink. It finds the pack through the link:

```bash
ln -s ~/src/bulletfarm/bin/bulletfarm ~/bin/bulletfarm
```

## Agent sessions

Use `bulletfarm agents list` to find the durable session ID on the selected
rig. The list shows the model and reasoning effort each session runs with,
marked `recorded` (its latest recorded response) or `configured` (the command
gc launched it with); see "Agent sessions" in `docs/guzzoline.md`.
`agents show ID` prints its current assignment, model and effort, and
`agents stop ID` suspends that one session. `agents attach ID` opens the existing live tmux
session read-only on the host. Detach with the tmux prefix and **d**. The
local panel opens a host terminal window for the same action, and shows the
session's console in the browser, read-only (see
[worktrees.md](worktrees.md#watching-an-agent)).

`agents list --run RUN` lists the agents of one run of any type, as the run's
**Agents** tab and the MCP tool `list_run_agents` do: those running first, with
their step, unit, model, effort and last activity, then the finished ones with
their time and result. When none is running it says what the run waits for.
Steps Gas City no longer keeps come from the usage history and show no step or
result.

## Run terminal

`bulletfarm terminal RUN` attaches the host terminal to the run's tmux session
in its worktree (from inside tmux it switches the client). `--open shell`,
`--open claude` or `--open codex` first opens a new window there: a shell, or
the harness program named by the `command` of that harness in the city's
`providers.toml` (else the harness name; no model is chosen). `--open ide`
opens a desktop IDE on the worktree folder: `BULLETFARM_IDE` names it,
otherwise `antigravity`, then `code`. The local panel shows the same session
in its Terminal tab, served only to the panel on the host over loopback; see
[worktrees.md](worktrees.md#local-terminal).

## Shell completion

Add `eval "$(bulletfarm completion bash)"` to Bash startup (`source <(...)`
loads nothing in the Bash 3.2 that macOS ships). In Zsh run
`autoload -Uz compinit && compinit` before `source <(bulletfarm completion zsh)`.
Both complete installed verbs, subcommands, flags, enum values and paths.

## How a verb is found and run

A verb is a directory `commands/<verb>/` holding:

| File | Used for |
|---|---|
| `command.toml` | `description = "..."`: the line shown by `bulletfarm --help` and `gc bulletfarm --help`. An optional `[bulletfarm]` table with `json = true` marks a read verb that supports `--json`. gc ignores this table. |
| `run.sh` | The verb itself. |
| `help.md` | What `bulletfarm <verb> --help` and `gc bulletfarm <verb> --help` print. If `command.toml` has no description, the first line of `help.md` is used instead. |
| `schemas/result.schema.json` | Required with `json = true`: how gc learns that the verb supports `--json`. Without it, gc 1.5.1 prints a schema-rollout warning on every `gc bulletfarm <verb> --json`, and that warning reaches every error message built from the verb's standard error. `tests/pack/json_schema_test.sh` checks both stay in step. |

To add a verb, add the directory. `bulletfarm` discovers it and needs no
change, and gc discovers it too.

`bulletfarm <verb>` runs `commands/<verb>/run.sh` directly, from the pack the
`bulletfarm` script lives in, and sets `GC_PACK_DIR` to that pack. It does not
go through `gc`, so it works before a city exists, and it shows no gc warnings
around `--json`. A verb that needs gc calls `gc` itself, as preflight does.

## Global flags

| Flag | Meaning |
|---|---|
| `--city DIR` | The city. Without it: `BULLETFARM_CITY_DIR`, then gc's `GC_CITY_PATH`/`GC_CITY`, then the city around the current directory (`lib/city-dir.sh`). |
| `--rig NAME` | The rig, by its name in the city. |
| `--rig PATH` | The rig, by its directory. A value that contains `/` (or is `.` or `..`) is a path, and the rig bound at that directory is used. |
| `--json` | One JSON document on stdout. Only verbs marked `[json]` in `bulletfarm --help` accept it. Other verbs exit 2. |
| `-h`, `--help` | The verb list, or a verb's help. |
| `--version` | The version and the pack directory the CLI belongs to; with `--json`, `{"version", "pack"}`. Takes no verb. `bulletfarm-cc version` reports the control center's. |

Without `--rig`, the rig is `BULLETFARM_RIG`, or else the only rig bound in
the city (`lib/rig-dir.sh`). A flag takes precedence over the environment.

The flags may come before or after the verb, in `--flag value` or
`--flag=value` form. Anything after `--` goes to the verb unchanged.

### The convention every verb follows

gc forwards its own global flags to a pack command as the command's first
arguments: `gc --city C --rig R bulletfarm v x` runs `run.sh --city C --rig R
x`. `bulletfarm` passes the flags the same way. Every `run.sh` therefore
starts with:

```bash
. "$PACK_DIR/lib/cli.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
```

`bf_cli_parse` exports the city and rig selection as `BULLETFARM_CITY_DIR`,
`BULLETFARM_RIG` and `BULLETFARM_RIG_DIR`, which `lib/city-dir.sh` and
`lib/rig-dir.sh` read. It sets `BF_JSON` and `BF_HELP`, and leaves the
remaining arguments in `BF_ARGS`.

## JSON output

The rules for a read verb's `--json` output:

- stdout carries exactly one JSON object and nothing else. Progress and
  diagnostics go to stderr.
- The exit code is the same as without `--json`.
- When the verb could not run (exit 2), stdout is empty and stderr says why.
- Build strings with `bf_json_str` and booleans with `bf_json_bool` from
  `lib/cli.sh`.

`bulletfarm --help --json` lists the verbs as
`{"verbs": [{"name", "description", "json"}]}`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Done: the action succeeded, or the answer is yes (preflight: ready). |
| 1 | The verb ran and the answer is no: a check or gate failed, or the action was refused. The output says which and why. |
| 2 | Could not run: bad usage, an unknown verb, `--json` on a verb without JSON, or the city or rig cannot be found. |

The CLI maps unexpected helper failures, including a missing executable, to
exit 2. Signals keep their conventional shell status, such as 130 for Ctrl-C.

## Unknown verbs

An unknown verb exits 2 and lists the verbs it might have meant: those within
two edits of it, and those that start with it or that it starts with.

```text
$ bulletfarm prefligt
bulletfarm: unknown verb 'prefligt'
Did you mean: preflight?
Run 'bulletfarm --help' for the verbs.
```

## Calling the control center

Service-backed verbs source `lib/control-api.sh` and call
`bf_api_request METHOD /api/v1/PATH [JSON_BODY]`. The helper sends the
request to the control center serving the selected city (`--city`, the
environment, or the city around the current directory):

1. `BULLETFARM_API_URL`, a loopback HTTP origin, when it is set;
2. else the address the city's control center recorded when it started,
   `<city>/.gc/bulletfarm/control-center.json` (removed when it stops);
3. else `http://127.0.0.1:7788`.

Before the first request it asks the service which city it serves
(`GET /api/v1/context`, `cityPath`). A service serving another city is
refused and nothing is sent; so is a city no control center answers for.
Nothing falls back to another city's control center. Two cities on one host
each run their own control center on its own port, e.g.
`bulletfarm-cc serve -city /path/to/city -listen 127.0.0.1:7799`. Pairing, devices, token accounting and preview
start/stop/status use this transport. When preview commands select a city
and rig, the service verifies that selection before touching the preview.
A successful response goes to stdout. An HTTP
refusal returns 1, and an unavailable service returns 2 with a diagnostic.

### Health and storage maintenance

`bulletfarm health` checks the control center, Gas City and SQLite and reports
current database/artifact sizes, measured hourly growth, table/index sizes when
available, backups and retention state. `--json` returns the same read model as
the Health workspace and MCP `get_health`. Exit 1 means any dependency or
storage read is degraded, the city is stopped or suspended, the served rig is
suspended (`gc status`; the line names the command that resumes it), or the
last doctor and preflight run since the control center started did not pass;
unavailable metrics are described rather than shown as healthy zeroes. A run
that waits for Gas City while the city or rig is halted says so in `show`
("Waiting for", "Can advance"), and `order list --activity` says enabled
automations do not run.

The Health workspace retains the confirmed backup, derived-history reset and
stale-worktree cleanup controls. Their CLI equivalents remain `db backup`, `db
reset`, `worktree list-stale` and `worktree clean-stale`; their MCP tools are
`back_up_database`, `reset_derived_history`, `list_stale_worktrees` and
`clean_stale_worktrees`.

Health › Readiness runs `bulletfarm doctor --json` and `gc bulletfarm
preflight --json` on demand (**Run checks**), never on a page read, and shows
each check's result, message and suggested fix with the time it was taken.
The control center keeps the last result in memory until the next run or a
restart. The API is `GET`/`POST /api/v1/readiness`; the MCP tools are
`get_readiness` and `run_readiness_checks`, which returns at once while
preflight runs.

### Move a city to the installed version

After an upgrade of Bullet Farm, `bulletfarm --city CITY upgrade-city` points
the city at the installed pack and runs preflight; `--check` only reads which
pack the city names, the installed one and the runs in flight. It refuses while
a run is in flight unless `--force` is given. Run the installed `bulletfarm`,
not `gc bulletfarm upgrade-city`, which is the city's own pack. The API is
`GET`/`POST /api/v1/city/pack`, the MCP tools are `get_city_pack` and
`upgrade_city`. When to use it, and what a city names:
[Upgrade](install.md#upgrade).

### Project profile

`bulletfarm profile show|edit|verify|approve|discover` reviews the commands
every gate runs on the rig (see [profile.md](profile.md#review-and-confirmation)).
The panel's Settings › Project tab and the MCP tools `get_project_profile`,
`edit_project_profile`, `verify_project_profile`, `approve_project_profile`
and `discover_project_profile` do the same through `show --json`,
`edit --if-sha256`, `verify --background`, `approve --if-sha256` and
`discover`. Approval and discovery confirm first in the panel: approval
changes what every gate runs, and the setup scout spends tokens.

### Run status and details

`bulletfarm status --rig RIG` lists active Feature, AI Manual QA and Code Review runs in that rig, including their type, state, who it waits for, source and progress. Type, state and waiting for are the panel's Runs list words, derived the same way from the recorded facts (`lib/panel-words.jq` mirrors the panel's `runWords.ts`): a run whose workflow step failed shows `Step failed` and `You: fix the failed step`, a gate that refused its step's last attempt shows `Gate decision`, while one that still checks a finished attempt shows as the gate the run waits for; `bulletfarm show` names the failed step. Older runs with missing metadata are marked Legacy run; gc's internal unit and crew convoys are never listed. A run whose result is recorded while its bead is still open (a Code Review whose workflow ended, passed or failed, a done AI Manual QA) is finished: as in the panel it is listed with the Harvest, not with the active runs. Add
`--finished` for the Harvest: closed Feature, AI Manual QA and Code Review
runs, newest first, then the finished runs still open (`list_runs` with `scope=finished`). Add
`--features-only` to show only pipeline roots. Add `--include-completed` to
include finished features and their recorded `publishedHead` revisions for QA.
`bulletfarm show RUN --rig RIG` reads the selected Feature, AI Manual QA or
Code Review detail. Its `Stages:` line lists the run's lifecycle stages in
order (✓ done, ▶ now, ◆ waiting for you, ✗ blocked or failed, · pending,
– skipped), computed by the server from recorded run metadata: the panel's
Progress view and `get_run` (`stages`) show the same list. It also shows the
confirmed current step, waiting reason, who can advance it and last
transition, plus assigned units and gate attempts. A Code Review run is its
review bead, the ID `bulletfarm review` prints; the ID of the review's gc
workflow root opens the same review.
Feature detail includes its design, token total and draft link, and once the
final gate ran its checks a `Verification on REVISION:` block: one `Check`
line per command with its result (passed, failed, skipped), what a final
check verifies and why one was skipped, then one `Criterion` line per
acceptance criterion: `Verified` with the command, tests and role that
verified it, `Left to Manual QA` with the reason, or `Not recorded` (the
panel's Verification tab and `get_run`'s `verification` show the same; see
[what the run verified](profile.md#what-the-run-verified)); QA includes
its pinned revision, plan, criteria and evidence; Code Review includes its
target, reviewed revision and publication-verified findings. Both commands
accept `--json` and `--city DIR`. They share the control center's run reader
and work while the server is stopped. A missing token total means the
collector has no observations for that run. After cleanup, an older gate may
retain only its verdict. Open the run in the panel or use the `get_run` MCP
tool for the same details.

A published draft can still fail the project's CI, which Bullet Farm neither
waits for nor runs. `bulletfarm checks RUN` reads the forge's check results for
exactly the revision the run published: one overall state, then each check with
its result, whether it is required and its link. `show` prints the same block
for a finished run and adds the state to its header, such as
`[Harvested, checks failing]`; `status --finished` has a CHECKS column, and
`bulletfarm checks` alone lists the 40 newest published runs. A missing
permission or a rate limit reads `Checks unknown` with the reason, never as
passed. The panel shows the checks on the run's Verification tab and in the
Harvest; the MCP tools are `get_run_checks` and `list_run_checks`. See
[check results](forge.md#check-results).

`bulletfarm rework RUN --note TEXT --failing-checks` reopens the run and gives
the Architect or Solo the checks that fail: name, link and, when the forge
offers a log, its end with credentials removed. The panel's **Rework with
these…** and the `failingChecks` field of `rework_run` do the same. Nothing
starts by itself. `--light` gives the work of a full run to
[one agent](design.md#one-agent-or-a-full-round), and `--criterion TEXT --becomes
TEXT` [changes an acceptance criterion](design.md#change-an-acceptance-criterion).

`bulletfarm review URL` says whether the findings will be posted on the
change or only recorded. `bulletfarm review-fixes RUN` lists the comments and
verified findings on a run's published revision and sends the chosen ones to
rework; see [selected findings and comments](witness.md#address-selected-findings-and-comments).

`bulletfarm changes RUN` lists committed changes after the recorded immutable
implementation baseline plus staged, unstaged and untracked files. Each file
shows its added and removed line counts and its scope: `committed`,
`uncommitted` (tracked, differs from the run branch's head) or `untracked`. The
draft PR/MR is built from commits only, so the scope tells what would be left
out. The header names the head commit, the branch and the totals. Add
`--path PATH` for one file's patch and `--context N` (3 to 500, or `all`) for
more unchanged lines around each change; a patch above 1 MiB is cut at a whole
line and marked truncated with its full line count. It distinguishes an empty
comparison from an unavailable worktree or missing legacy baseline, and never
creates or modifies a checkout. Hands work in their own unit worktrees, so
their changes appear only after the integrator merges them into the run
branch. The run's Changed files tab and MCP `get_run_changes` (with `path` and
`context`) expose the same read; patches are fetched only for the selected
file.

### Clarifying questions

`bulletfarm dispatch SPEC --questions ask|assume` decides whether the
Architect (full flow) or Solo (direct flow) may first ask up to five
design-changing questions; `ask` is the default. A run with questions waits in
phase `awaiting_answers`. `bulletfarm questions RUN` shows them with the
proposed defaults; `bulletfarm answer RUN --answer q1=TEXT [--answer q2=TEXT]
[--defaults]` answers and releases the run (`--defaults` alone accepts every
proposed default). Answers are committed in the spec folder's `questions.md`.
The run's Progress view and the `get_run_questions` and
`answer_run_questions` MCP tools do the same.

When an answer changes what the spec asks for, change the spec in the same
command: `--spec PATH=FILE` replaces a file of the run's spec folder. The change
is committed with the answers on the run branch, and the code, the Tester and
the final gate go by it. Only files the folder already has can be changed, not
`questions.md`, `design.md` or anything behind a symbolic link.

`bulletfarm correct RUN [--answer q1=TEXT] [--note TEXT] [--spec PATH=FILE]`
corrects an answer later, adds a fact, or changes the spec. The panel's
**Correct…** and the `correct_run` MCP tool do the same.

| The run | What a correction does |
|---|---|
| The Architect writes the design | The design is refused until it follows the correction; no review is spent on the outdated one |
| The design is in review | The review finishes; its findings and the correction go to the Architect together, for one new revision and one more review |
| The design waits for approval | It goes back to the Architect at once |
| The design is accepted, or Solo works | Refused: use `rework RUN --note TEXT` once the draft is published |
| A direct run that stopped | Recorded; `resume RUN` gives it to Solo first |

### Manual QA of a finished feature

`bulletfarm qa RUN` starts hands-on QA against the published revision.
`bulletfarm qa reports RUN` shows each attempt and the observed result for
each criterion. Both accept `--json`. The run panel and the
`start_manual_qa` and `list_manual_qa_reports` MCP tools use the same
dispatch and history. See [Manual QA](manual-qa.md).

### Draft-to-ready QA automations

`bulletfarm qa-order` manages the second automation type independently of Code
Review. Create a disabled watch, inspect it, then explicitly enable it:

```sh
bulletfarm qa-order create qa-demo --forge github --repository acme/storefront
bulletfarm qa-order list --json
bulletfarm qa-order enable qa-demo
```

Use `qa-order create NAME --settings JSON` or `--file PATH` for an optional
host, rig, description, interval or timeout. `qa-order edit` accepts the same
settings or file input and preserves the enabled state. `qa-order disable NAME`
pauses the watch and `qa-order remove NAME` deletes it. The CLI, panel and MCP
tools `list_qa_orders`, `create_qa_order`, `edit_qa_order`,
`set_qa_order_enabled` and `remove_qa_order` use the same validated city order
files.

`bulletfarm qa-sweep qa-NAME` runs one sweep. The first observation only
establishes state: an already-ready PR/MR is not a transition. A previously
observed draft becoming ready starts QA for its matching finished feature at
the pinned published revision. Repeat delivery and later draft/ready cycles at
the same head are deduplicated; a new revision is eligible after a new observed
transition. A failed change is reported without starving later viable changes.
`bulletfarm qa-order verify qa-NAME [--settings JSON] [--json]` is its dry run:
each open PR/MR with whether the next sweep would start QA on it or why it
would skip it. It writes nothing and spends no tokens; the panel wizard's
Verify step and the `verify_qa_order` MCP tool use it.
See [Orders and automations](orders.md#ai-manual-qa-orders).

### Automation activity and Run now

`bulletfarm review-sweep review-NAME --json` and `bulletfarm qa-sweep qa-NAME
--json` run one sweep now instead of waiting for the interval; this is "Run
now" in the panel and the `sweep_review_order` and `sweep_qa_order` MCP tools.
A sweep spends tokens on every run it starts. Its JSON says what happened
(`started`, `disabled`, `paused`, `busy` or `limited`) and lists the started
runs.

`bulletfarm order list --activity` and `bulletfarm qa-order list --activity`
add each automation's last run (time, outcome and run id), which the control
center reads from the rig's beads, and its last check. `bulletfarm order list`
and `bulletfarm order show NAME` (and `qa-order list|show`) print the last
check without the control center: when the automation last looked, on its
interval or by Run now, and what came of it, also when it started nothing or
failed. MCP's `list_review_orders` and `list_qa_orders` carry it as
`lastCheck`. See [The last check](orders.md#the-last-check). `bulletfarm qa-order runs qa-NAME` lists
the QA runs one automation started (MCP `list_qa_order_runs`), and
`bulletfarm review-history --order review-NAME` the reviews one Code Review
automation completed.

`bulletfarm review URL` starts one Code Review and prints its run ID. A change
that is being reviewed, or whose head was already reviewed, is skipped with
the existing run named; `--force` reviews a finished one again, never an
active one. After a new head it covers what changed since the earlier review;
`--full` makes it cover the whole change. See [Run one review now](orders.md#run-one-review-now).

`bulletfarm review --settings JSON --dry-run` previews which changes
automation settings would match before they are saved, as the panel's wizard
does in its Verify step (MCP `dispatch_review` with `settings`).

## Guzzoline model prices

`bulletfarm prices list` shows rates in USD per million tokens. For example,
`bulletfarm prices set example-model 2 8 0.2 2.5` sets input, output,
cache-read and cache-write rates for that model. Rates also apply to earlier
usage. A model without a price has an unknown cost unless the source recorded
an amount. A seventh number is the rate of one-hour cache writes, for a vendor
that charges them differently. The Guzzoline panel and the `list_model_prices`
and `set_model_price` MCP tools use the same city configuration.

`bulletfarm prices published` shows the vendor's published prices of the models
the city configures or has used, with the address they were read from and the
date. Nothing applies until you confirm it: `bulletfarm prices confirm MODEL...`
saves the ones you name (MCP `list_published_prices` and
`confirm_published_prices`; **Review published prices** on the Prices page). See
[Model prices](guzzoline.md#model-prices).

`bulletfarm tokens --group day|track|role|model|effort` (also available as
`bulletfarm usage`) groups the four token
categories and the current estimated cost. Days use UTC; `--from DAY` and
`--to DAY` (YYYY-MM-DD, both included) limit the range. `--group effort`
compares the reasoning efforts responses were recorded with, and `--effort
LEVEL` (`low`, `medium`, `high`, `xhigh`, `max`, or `unrecorded`) limits any
grouping to one of them, as the Spend page's Effort filter and the `effort`
argument of `get_usage` do. Use `--group run`
to rank pipeline runs and Code Review reviews, then `--group unit --run ID` to
inspect the assignments. The Guzzoline spend chart and `get_usage` MCP tool
read the same observations. An incomplete cost is shown as unpriced.

`bulletfarm tokens report` reconciles imported executions by formula, with run
wall-clock time, new tokens, cache reads and estimated cost.
Add a run ID (`bulletfarm tokens report RUN`) to drill into every claimed
attempt, role, model, reasoning effort and unit. Repeated roles and retries remain separate;
attempt totals reconcile to the execution and formula without double counting
nested units. Runs or attempts with no observations are marked as missing
telemetry. Models without a configured rate make the affected cost unpriced.
Usage with no imported execution remains in an explicit unattributed total.

For a finished run the report also shows where its time went, per step and in
total: agent work, gates, waiting for gc, waiting for a person, and what the
records do not explain, with the reason. See
[Where a run's time went](guzzoline.md#where-a-runs-time-went).

`FIRST RESPONSE S` is the claim-to-first-response interval: session startup and
context preparation, a small part of the waiting. Execution is measured from
the first response to claim close. These durations are null when their endpoint
is unavailable. Input tokens are not presented as a measurement of context
rereading, and no monetary handoff cost is invented from them. The Guzzoline
formula report and `get_usage_report` MCP tool expose the same data. See
[Guzzoline usage accounting](guzzoline.md) for collector and attribution rules.

`bulletfarm budget show [RUN]` displays token limits and alerts for a run,
the current UTC day, and Code Review for that UTC day. Set the default for each
run with `bulletfarm budget set run 100000`, or override one with
`bulletfarm budget set run 200000 RUN`. Set city limits with
`bulletfarm budget set day 500000` and `bulletfarm budget set review 50000`
(the Code Review budget; its stored identifier `witness` is still accepted and
is the `scope` in `--json`). The table uses the panel's Guzzoline words:
`Each run`, `Today (UTC)`, `Code Review today (UTC)`, and `Within budget`,
`Close to limit`, `Over budget` or `Unlimited`.
Zero disables a limit. `bulletfarm budget inherit RUN` restores the run
default. Usage includes input, output and both cache categories. At 80%
the panel shows a warning and `get_budgets` returns `warning`; at 100% it
returns `exhausted`. The Guzzoline panel and `set_budget` change the same limits.

When a completed agent assignment reaches a limit, Bullet Farm defers its
iteration in the rig's bead store. The artifact stays in place. Gas City waits
to run the check and start dependent work. The control center checks the hold
after a limit change and once per minute. When all applicable limits allow
work, it closes the original iteration and Gas City runs its normal gate.
A daily limit can also clear at midnight UTC. A blocked pipeline receipt still
stops immediately for human review. The checker imports available observations
before comparing usage to limits. Missing transcripts are reported in the
accounting log.

### A dispatch that did not start

Dispatch runs preflight, which includes the project profile check, and then
checks that the target branch carries the confirmed
`.bulletfarm/profile.toml`. Both happen before a run is recorded. When one
fails, dispatch reports only the failing check and records nothing.

A later failure can leave a recorded run that has not started.
Dispatch then names the run: `run RUN did not start. Resume with
bulletfarm resume RUN, or abort it with bulletfarm abort RUN`.
The panel's New run dialog shows the same run, with Resume run and Abort
run, and the run's Next line offers Resume afterwards. The API returns its
id as the error's `runId`. The MCP tools are `resume_run` and `abort_run`.

### Resume a failed step

When a step of a feature run fails after its last attempt, fix the cause
the gate error names, then continue with `bulletfarm resume RUN [--json]`
instead of aborting and dispatching again. Gas City cannot reopen a finished
workflow, so resume cooks a new one holding only the failed step's
remaining work, attaches it to a resume record of the run
(`RUN-resume-N`) and makes it the run's current workflow. The run keeps its
branch, worktree, starting commit and finished work.

| Failed step | What resume runs | Tokens |
|---|---|---|
| Any role gate whose agent work passed, then publication failed (forge setting, full checks, push) | The publication gate on the verified revision (`bf.verified_head`) | none |
| A unit (full), blocked or failed | Only that unit, from the step that stopped. Finished, committed work goes to its gate first, and an agent works only if the gate refuses; a defect a test showed goes back to the Hand, then the Tester. The passed units stay; the units that need it and the integration follow | yes |
| `integrate`, work not verified | The Integrator, over the passed units | yes |
| `solo` (direct) | Solo's gate on its finished, committed work; Solo works only if the gate refuses, or when there is no such work. No questions are asked again | yes, unless the gate passes |
| `clarify` (direct) | Solo, without asking questions again | yes |
| `test` (direct) | The Tester, on the passing Solo revision; Solo first when you corrected the run since | yes |
| `plan` or `clarify` (full) | A new Architect design revision | yes |
| `review` | An independent review of the same design; a new Architect revision when you corrected the run since | yes |
| None: the change is published and the run was never closed (it stays in `draft`) | Nothing: resume closes the run | none |
| None: the design was returned and the next revision was never queued (the run stays in `replanning`) | The Architect, on that revision; the revision number stays, and repeating resume queues nothing more | yes |
| `publish` or `resolve` of an update (`bulletfarm update`), merge refused | The publication gate when the worktree holds a committed merge the gate has not refused; otherwise the Integrator or Solo finishes the merge | none, or yes |

Publication resume refuses when the run branch moved from the verified
revision and names the revision to restore: anything else would reach the
forge unverified. An update is the exception: its gate checks the whole merged
revision, so a repair you committed by hand is published from there. Only the publication gate pushes or opens the draft, and
it reuses an open draft for the run branch instead of opening a second one.
A unit's round has its own record (`UNIT-resume-N`) and workflow; the run's
workflows stay as they are and go on once the unit passes. Repeating an
interrupted resume continues the same round. When units it needs conflict, a
unit stops before its agent starts: resolve and commit the merge in the
worktree the message names, then resume.
A run that predates specialist crews is not resumed. `bulletfarm show RUN`, MCP `get_run` and the panel say whether
Resume applies (`nextAction.resume`) and whether it spends tokens; the
panel's Next line offers **Resume…** with a confirmation.

### Abort an active run

`bulletfarm abort RUN [--json]` cancels the run's native assignments, including
steps held at their token budget. Use the feature convoy, the Manual QA run
ID, or the Code Review intake or workflow ID. The panel asks for confirmation
under Runs, Manual QA, Review a change, or an exhausted run's Guzzoline budget.
The MCP tool is `abort_run`.

Abort suspends active Bullet Farm sessions assigned exclusively to the run,
stops its preview and removes its safely archived worktrees. The command
reports any checkouts with local files or unpublished commits. After saving
those changes, repeat the command to retry cleanup. A checkout that is already
gone, as after [a lost city](operator-guide.md#a-city-was-lost), does not stop
it: the branch is removed when origin has its commits, and otherwise kept and
named (`Kept branch`, `keptBranches`). When a session also
holds unrelated work, abort reports the conflict and leaves its runtime and
checkouts available. Code Review keeps its audit files and skips the canceled
revision on scheduled sweeps. To request that revision again, use
`bulletfarm review --order ORDER --force CHANGE`.

Aborting a rework or an update of a published run ends only that round. The run
is Harvested again with its published revision and its verification, `show` and
the panel note the aborted round, and another rework can start. The checkouts
stay until the change is merged, back at the published revision. What the round
had committed or left uncommitted is kept on local branches,
`bulletfarm/aborted/RUN/rework-N/...`, which abort names (`savedBranches`);
delete them when you no longer need them. A run aborted during a rework by an
older version reads as Aborted: run `bulletfarm abort RUN` once more to finish
it.

### Retry or skip a gate

`bulletfarm show RUN` prints a gate control ID when a feature's gate refused
the last attempt of its step and Gas City has not closed the step. A gate that
has not run yet, or a step with attempts left, needs no decision. Retry the original receipt
and checkout with `bulletfarm retry-gate RUN ITERATION`. The gate runs as Gas
City runs it, not in your shell: the same `HOME`, `PATH` and variables, the forge
credentials recorded for the city, and no terminal to ask on. The panel and MCP
start it the same way, so all three give the same answer. The result reports
the verification outcome and original attempt number. Gas City continues to
own scheduling and its automatic retry policy.

To skip a pending verification, use
`bulletfarm skip-gate RUN ITERATION --reason "Why this verification is being skipped"`.
The CLI records the local account or an explicit `--operator NAME`. The
panel and the MCP tools `retry_gate` and `skip_gate` record the authenticated
administrator. Run history keeps the operator and reason after Gas City
cleans up the workflow. A skipped verification leaves the run ineligible to
publish a draft. A blocked agent receipt stays with the operator for resolution.
