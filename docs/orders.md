# Orders and automations

A review order switches Code Review on for one repository on one forge. It says
which forge and repository to watch, how often to look, whether findings are
posted or only recorded, which pull/merge requests qualify, and how much one
order may do at once. This page is the file format. `lib/orders.sh` reads and
checks it.

## Manage orders

Create a disabled order, inspect it, then enable it:

```bash
bulletfarm --city "$CITY" order create review-demo --forge github --repository demo/project
bulletfarm --city "$CITY" order list --json
bulletfarm --city "$CITY" order enable review-demo
```

For custom filters and caps, supply a complete order file with
`order create NAME --file PATH` or `order edit NAME --file PATH`. An edit
preserves the enabled state. Use `order disable NAME` to pause the order
and `order remove NAME` to delete it. Changes appear on gc's next scan.
The command uses a directory lock and a same-filesystem rename
so concurrent commands validate against the current order files.

In the control center the product word is **automation**: open
**Automations** (`/#/automations/rules`), choose **New automation**, then
**Code Review**. The wizard opens in a dialog: repository, what to review
(filters), how to review (findings posted or report only, how often to check,
and limits), then a review of every setting. **Create automation** saves the
rule disabled; **Create and enable…** saves it and asks to enable it.

The **Rules** tab lists Code Review and AI Manual QA automations in one table,
with filters for type, state and repository kept in the address. Turning a
rule's switch on asks first and says what the rule will do (how often, how
many changes, whether it posts to the forge, that it spends tokens); turning
it off applies at once. The row menu holds **Review a change…**, **Edit…**
(which keeps the switch setting, and names the change when an edit starts
posting findings) and **Remove automation…**, which asks for confirmation and
keeps the repository's review history. A rule paused after repeated failures
shows one banner with **Resume…** and its CLI equivalent. **History** lists
completed reviews; **Schedule** lists every gc order in the city, the
automations first and the city's own maintenance orders on request.

The panel lists rules with `GET /api/v1/review-orders`. It creates,
updates and removes a named rule with `POST`, `PUT` and `DELETE` on
`/api/v1/review-orders/{name}`. To change only the switch, send
`{"enabled":true}` or `{"enabled":false}` to the same path with
`/enabled` appended, using `PUT`. Create and edit pass the settings to
`bulletfarm order create|edit NAME --settings JSON`, which validates them
with the same checker as file-based edits.

## AI Manual QA orders

A QA order watches one GitHub repository or GitLab project for a specific
transition: a PR/MR previously observed as a draft becomes ready for review.
It then starts AI Manual QA for the matching finished source feature at its
pinned published revision. A QA order and a Code Review order may watch the
same repository; a duplicate QA order for the same forge, host and repository
is rejected.

Create a disabled order, inspect it, then explicitly enable it:

```bash
bulletfarm --city "$CITY" qa-order create qa-demo --forge github --repository acme/storefront
bulletfarm --city "$CITY" qa-order list --json
bulletfarm --city "$CITY" qa-order enable qa-demo
```

Use `qa-order create NAME --settings JSON` or `--file PATH` to supply an
optional `host`, `rig`, `description`, `interval` or `timeout`. `qa-order edit`
accepts settings or a complete replacement file and preserves the enabled
state. `qa-order disable NAME` pauses the order; `qa-order remove NAME` deletes
it. Every write is validated with the other QA orders and atomically renamed
into the city's `orders/` directory.

In the control center, open **Automations → New automation**, choose **AI
Manual QA**, and complete the wizard: repository, schedule, a **Verify** dry
run, then a review that states the observed-draft-to-ready trigger. Saving returns to **Rules** with
the new rule disabled. Its switch enables it after a confirmation or disables
it at once; edit and remove behave like their CLI equivalents.

The panel uses `GET /api/v1/qa-orders`, `POST`, `PUT` and `DELETE` on
`/api/v1/qa-orders/{name}`, and `PUT /api/v1/qa-orders/{name}/enabled`. MCP
exposes the same operations as `list_qa_orders`, `create_qa_order`,
`edit_qa_order`, `remove_qa_order` and `set_qa_order_enabled`.

### Verify: a dry run

`bulletfarm qa-order verify qa-NAME [--settings JSON] [--json]` lists every
open PR/MR in the watched repository with what the next sweep would do: start
AI Manual QA (with the finished feature run it would test) or skip it, with
the cause: `draft` (still a draft), `not_seen_as_draft` (ready when first
seen), `no_transition` (ready at the last check too), `already_started` (QA
already started for this change at this head), `no_source_feature` or
`ambiguous_source_feature` (no single finished feature published at this
change and head), or `invalid_change`. It applies the sweep's own rules to the
automation's recorded observations and the rig's beads, and writes nothing:
no observation, no QA run, nothing on the forge, no tokens. A disabled
automation is assessed as if enabled. `--settings` assesses unsaved settings
under the name, from a private staging file gc never scans; the saved
automation's observations count only while it watches the same repository.

The wizard's Verify step, `POST /api/v1/qa-orders/{name}/verify` (body
`{}` or `{"settings": {...}}`) and the MCP tool `verify_qa_order` run the same
verb.

A QA file is named `qa-<name>.toml` and contains only `[order]` and `[qa]`:

```toml
[order]
description = "AI Manual QA: acme/storefront draft to ready"
trigger = "cooldown"
interval = "5m"
exec = "gc bulletfarm qa-sweep qa-demo"
enabled = false
timeout = "10m"

[qa]
forge = "github"
repository = "acme/storefront"
rig = "demo"
```

`host` is optional and defaults to `github.com` or `gitlab.com`; `rig` follows
[The order's rig](#the-orders-rig). Intervals range from 1 minute to 24 hours and timeouts
from 10 seconds to 1 hour. `lib/qa-orders.sh` applies the same strict TOML
subset, order-name rules and atomic-write requirements as review orders.

### Draft-to-ready sweep semantics

gc invokes `gc bulletfarm qa-sweep <name>` on the configured cooldown. A
disabled order exits before contacting the forge. The first observation of a
change records its draft/ready state without starting QA, so an existing ready
change is never mistaken for a transition. Only a previously observed draft
that becomes ready qualifies.

The sweep deduplicates repeat delivery of a transition for the same change and
head, including repeated draft/ready cycles at an unchanged head. A new head
becomes eligible only after another observed draft-to-ready transition. It
also checks existing QA convoys before dispatch so a crash cannot create a
duplicate run. The matching source feature must be finished, unique and
published at the requested revision; missing or ambiguous prerequisites are
reported rather than silently selecting another feature.

Each automatic QA convoy records `bf.qa_order`, `bf.qa_change_number` and
`bf.qa_change_url`, so Runs, the source feature history, CLI and MCP can trace
the result back to its rule and PR/MR. Observation or dispatch failures are
isolated per change: the sweep continues to later viable changes and reports
every failure. A failed dispatch retains the prior draft observation for a
later retry.

## Where orders live, and why

**One file per watched repository, in the city: `<city>/orders/review-<name>.toml`.**
Each file is a real Gas City order. gc runs it on its schedule; Bullet Farm
adds its own tables to the same file.

- **gc does the scheduling.** gc scans `<city>/orders/*.toml` as city-level
  orders and picks up a new or changed file within a minute, without a
  restart. Every review order is an `exec` order with a `cooldown` trigger: on
  each interval gc runs `gc bulletfarm review-sweep <name>`, and the sweep
  reads the rest of the file. We write no scheduler of our own.
- **One place holds each setting.** `enabled` and `interval` are gc's own
  `[order]` fields. Bullet Farm keeps no copy of them. When gc says an order
  is off, it is off. Nothing has to be generated or kept in sync.
- **The city holds it, not the pack.** Operators create, edit, enable, disable
  and remove orders while the city runs, from the CLI, the panel or MCP. The
  pack is a shared, versioned, public directory that operators never write to.
  gc also runs a pack's `orders/` in every city that imports the pack, once for
  every rig. That suits a housekeeping track, not "watch acme/storefront". The
  city is also where the operator's other configuration lives (`city.toml`,
  `providers.toml`), and the city may be committed and shared.
- **Not in the rig.** gc can read a rig's own `orders/`, but that directory
  is inside the repository under review, and a run never modifies a rig.

gc 1.5.1 decodes an order file loosely: it reads `[order]` and ignores other
tables. A `[review]` table next to it is accepted without a warning by
`gc order list`, `gc order show`, `gc config show --validate` and `gc lint`.
The test suite checks this against the installed gc.

### Orders every city runs

The pack's `orders/` holds one housekeeping order, `dolt-cleanup`. Every four
hours it removes stale Dolt test databases that no rig uses and stops orphaned
`dolt sql-server` processes, through `gc dolt-cleanup`, which decides what is
stale. It replaces gc's own order `mol-dog-stale-db` (the `bd` pack of gc
1.5.1), which starts a model session at every run to execute a fixed script: an
idle city spent about 0.5 million tokens every four hours on it. The limits are
the same. A dry run comes first; an error, an unsafe name, a blocker or more
than 20 databases stop it before a change, and the order then shows as failed
with the reason.

A new city's `city.toml` turns gc's order off with `[orders] skip`, and
`bulletfarm upgrade-city` adds that to an older city. Preflight names the cost
(`idle-cost`) while the order is on.

The same list turns off seven more of gc's orders that a Bullet Farm city has no
use for, each with the reason next to it. In a trial city they were three of
every five firings and more than half of the time orders held up gc's cycle,
which also delays the start of agent sessions. Orders that recover the store,
release orphaned work or remind you of a waiting decision stay on. Remove a name
from the list to turn that order on again.
`bulletfarm order scheduled` lists every order of a city.

### What gc does with a bad file

- **A file that is not valid TOML makes gc drop every order in the city.**
  That includes gc's own housekeeping orders. Whatever writes an order file
  must check it first and then rename it into place (see
  [Writing an order file](#writing-an-order-file)).
- An `[order]` table that parses but is wrong, such as a bad interval, is
  skipped. gc shows an error and keeps the other orders.
- `gc config show --validate` does not look at orders at all.

`lib/orders.sh` therefore checks more than gc does. It reads only a strict
subset of TOML, so every file it accepts is one gc can parse too.

## The format

The defaults below (report-only, the caps, the `ai-reviewed` label) and the
`rig` and `reviewed_label` fields were confirmed by the owner on 2026-12-04.
Re-review after new pushes and a token budget per order are left for later.

```toml
[order]                      # gc's own table
description = "Code Review: review new pull requests of acme/storefront (GitHub)"
trigger = "cooldown"
interval = "5m"
exec = "gc bulletfarm review-sweep review-github-acme-storefront"
enabled = true

[review]                     # Bullet Farm: what to watch
forge = "github"
repository = "acme/storefront"
mode = "report"

[review.filters]             # which PRs/MRs qualify (all optional)
labels_exclude = ["no-ai-review"]

[review.caps]                # how much one order may do (all optional)
max_reviews_per_sweep = 5
```

### The file name is the order's name

gc names an order after its file: `review-github-acme-storefront.toml` is the
order `review-github-acme-storefront`. That name is used everywhere: in
`gc order list`, on the command line, in history and in the panel.

- The name is `review-` followed by lowercase letters, digits and `-`. It is
  at most 64 characters and does not end in `-`. Regular expression:
  `^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$`.
- The file ends in `.toml`. gc also accepts `<name>.order.toml`; review orders
  do not use that form.
- By convention the name is `review-<forge>-<repository>`, with `/` and any
  character outside `a-z0-9-` replaced by `-`. If that name is already taken,
  pick another. The convention only helps people. Nothing reads the name back
  into a forge or repository.
- Every file in `orders/` whose name starts with `review-` is a review order
  and must pass the check. Other files there belong to the operator or to gc,
  and Bullet Farm ignores them.

### `[order]`: gc's table

Only these keys are allowed. Every other gc order key (`formula`, `pool`,
`schedule`, `scope`, `env`, ...) is refused, because a review order does not
use it.

| Key | Type | Default | Rule |
|---|---|---|---|
| `description` | string | `""` | Free text, shown by `gc order list/show`. |
| `trigger` | string | required | Exactly `"cooldown"`: a sweep runs `interval` after the last one. |
| `interval` | duration | required | How often to look for new PRs/MRs: from `1m` to `24h`. The commands write `5m` when not told otherwise. |
| `exec` | string | required | Exactly `gc bulletfarm review-sweep <name>`, where `<name>` is this file's order name. |
| `enabled` | boolean | `true` | `false` turns the order off. gc then leaves it out of `gc order list` and never runs it. Creating an order writes `false` (task bf-asb.2.2). |
| `timeout` | duration | gc: `300s` | How long one sweep may run before gc kills it: from `10s` to `1h`. The city's `[orders] max_timeout` caps it further. |

A **duration** is a string of whole numbers with the units `h`, `m` and `s`,
in that order: `"90s"`, `"5m"`, `"1h30m"`. This is a subset of Go durations,
which is what gc parses.

### `[review]`: what to watch

| Key | Type | Default | Rule |
|---|---|---|---|
| `forge` | string | required | `"github"` or `"gitlab"`. |
| `repository` | string | required | GitHub: `owner/name`. GitLab: `group[/subgroup...]/project`. Each part uses only letters, digits, `.`, `_` and `-`. No URL, no `.git` suffix, no `.` or `..` parts. This is the value `lib/forge.sh` takes. |
| `host` | string | `github.com` / `gitlab.com` | For GitHub Enterprise or self-hosted GitLab: a host name with an optional `:port`, without a scheme or path. |
| `mode` | string | `"report"` | `"post"`: the review gate posts findings and the reviewed label to the PR/MR. `"report"`: findings are recorded in review history and nothing is written to the forge. Reviewers never write to the forge in either mode. |
| `rig` | string | `""` | The rig whose Bullet Farm agents run the reviews and whose checkout they read. Letters, digits, `-` and `_`. See [The order's rig](#the-orders-rig). |
| `reviewed_label` | string | `"ai-reviewed"` | In post mode, the gate adds this label after posting. The sweep skips any PR/MR that carries it, in either mode. A person can therefore add it to stop a review. 1–50 characters, no comma, no leading or trailing space. |

Two orders in one city may not watch the same repository: the same `forge`,
the same host (after defaults) and the same `repository`, compared without
regard to case. `bf_order_validate_dir` checks this across the directory.

### The order's rig

An automation runs in one rig, and its saved file names it. Create, edit and
enable (CLI, panel and MCP alike) check `rig` against the rigs bound in the
city: an order that names no rig is saved naming the city's only rig; in a
city with several rigs it must name one; a rig that is not bound is refused
(exit 2, naming the setting). Disable and remove never need a rig.

`bulletfarm rig add` keeps existing automations running: before it binds a
second rig, it names the first rig in every review and QA order that names
none (`commands/order/pin-rig.rb`), each validated with every other order and
renamed into place. An older order that still names no rig runs while the city
has one rig. Once it has several, `order list` and `qa-order list` report the
order's `problem`, the panel marks it "Cannot run", and its sweep and Run now
stop with exit 2 naming the setting to fix, before any forge or beads call.
Edit the automation and choose its rig.

### `[review.filters]`: which PRs/MRs qualify

The table and each key are optional. An empty list means "no restriction".
On a public repository set `authors`: reviewers read the change with the
operator's own harness, and anyone can open a PR there.
A PR/MR is reviewed only when it passes **every** filter:

| Key | Type | Default | Passes when | Entry rule |
|---|---|---|---|---|
| `authors` | list of strings | `[]` | the author is in the list (case-insensitive) | a user name: no space or comma (`renovate[bot]` is fine) |
| `labels_include` | list of strings | `[]` | it carries **at least one** of these labels (case-insensitive) | no comma |
| `labels_exclude` | list of strings | `[]` | it carries **none** of these labels (case-insensitive) | no comma; not also in `labels_include` |
| `target_branches` | list of globs | `[]` | its target branch matches **at least one** glob | no space |
| `paths` | list of globs | `[]` | **at least one** changed file (its path, or its old path if renamed) matches at least one glob | relative to the repository root: no leading `/` or `./` |
| `skip_drafts` | boolean | `true` | it is not a draft, or this is `false` | |
| `max_changed_lines` | integer | `0` | `0`, or its added plus removed lines are at most this | 0 – 1,000,000 |

For every list, no entry may be empty or start or end with a space, and no
entry may appear twice (case-insensitive).

The **globs** follow shell `case` rules and match the whole string. `*` is
any run of characters, including `/`. `?` is one character. `[...]` is one
character from a set. So `release/*` matches `release/1.4/rc1`, `src/*`
matches everything under `src/`, and `**` means the same as `*`.

The values are compared with the fields of the forge interface's **PR** shape
(`author`, `labels`, `draft`, `target_branch`, `changed_lines`) and **File**
shape (`path`, `old_path`); see [forge.md](forge.md). `paths` needs one more
forge call for each PR/MR, so the sweep applies it last.

### `[review.caps]`: how much one order may do

The table and each key are optional.

| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `max_reviews_per_sweep` | integer | `5` | 1 – 50 | The most reviews one sweep starts. Qualifying PRs/MRs beyond the cap wait for the next sweep. |
| `max_parallel_reviews` | integer | `2` | 1 – 10 | The most reviews of this order in flight at once. A sweep starts none while the order is at the limit. |
| `max_inline_comments` | integer | `5` | 0 – 100 | The most inline comments the gate posts on one PR/MR, the most severe first. The rest go into the summary, one line each (severity, `file:line`, claim). `0` means a summary only. The panel, `bulletfarm show` and MCP `get_run` have every finding in full. |
| `pause_after_failures` | integer | `3` | 0 – 20 | After this many failures in a row, the order pauses and the panel shows a banner. `0` means it never pauses. See [Review failures and resuming an order](#review-failures-and-resuming-an-order). |

## Examples

Both repositories are invented, and both orders are report-only. The files
are also kept as test fixtures in `tests/fixtures/orders/`, and the tests
check that these blocks match them.

<!-- example: review-github-acme-storefront.toml -->
```toml
# Code Review review order for acme/storefront on GitHub (docs/orders.md).
# Report-only: findings are recorded, nothing is posted to the forge.

[order]
description = "Code Review: review new pull requests of acme/storefront (GitHub)"
trigger = "cooldown"
interval = "5m"
exec = "gc bulletfarm review-sweep review-github-acme-storefront"
enabled = true

[review]
forge = "github"
repository = "acme/storefront"
mode = "report"

[review.filters]
authors = []
labels_include = []
labels_exclude = ["no-ai-review", "dependencies"]
target_branches = ["main", "release/*"]
paths = ["src/*", "web/*"]
skip_drafts = true
max_changed_lines = 1500

[review.caps]
max_reviews_per_sweep = 5
max_parallel_reviews = 2
max_inline_comments = 5
pause_after_failures = 3
```

<!-- example: review-gitlab-acme-billing.toml -->
```toml
# Code Review review order for acme/billing on GitLab (docs/orders.md).
# Report-only, and created disabled: enable it once the filters look right.

[order]
description = "Code Review: review new merge requests of acme/billing (GitLab)"
trigger = "cooldown"
interval = "15m"
exec = "gc bulletfarm review-sweep review-gitlab-acme-billing"
enabled = false

[review]
forge = "gitlab"
repository = "acme/billing"
mode = "report"

[review.filters]
authors = ["dana-dev", "erik-dev"]
labels_include = ["ready-for-review"]
target_branches = ["develop"]
skip_drafts = true

[review.caps]
max_reviews_per_sweep = 3
max_parallel_reviews = 1
```

## The TOML subset

A review order is written in this subset of TOML. Anything outside it is
refused with a message that names the line:

- `# comments`, either on their own line or after a value;
- `[table]` and `[table.sub]` headers; each table appears once;
- `key = value` with a bare key (letters, digits, `_`, `-`), once per table;
- values: `"basic strings"` with the escapes `\" \\ \n \t \r \b \f \uXXXX`;
  `'literal strings'`; whole numbers without leading zeros; `true` or
  `false`; and lists of strings, `["a", 'b']`, which may span lines and may
  hold comments and a trailing comma.

The following are not used: dotted or quoted keys, `[[arrays of tables]]`,
`{ inline tables }`, multi-line strings, floats, dates, `\U` escapes and
numbers with `_`, `+`, hex, octal or binary forms. CRLF line endings are
accepted.

## Checking and reading orders

```bash
. lib/orders.sh
bf_order_validate "$CITY/orders/review-github-acme-storefront.toml"   # 0 / 1 / 2
bf_order_json "$CITY/orders/review-github-acme-storefront.toml"       # normalized JSON
bf_order_validate_dir "$CITY/orders"                                  # all of them, no duplicates
```

The same checks run as a command:

```bash
lib/orders.sh validate FILE...
lib/orders.sh json FILE
lib/orders.sh validate-dir DIR
```

| Exit | Meaning |
|---|---|
| 0 | valid |
| 1 | invalid: one line per problem on stderr, `FILE:LINE: [table] key: what is wrong`. Every problem is listed, except after a syntax error, where reading stops. |
| 2 | cannot run: the file is missing, unreadable or a directory, jq is missing, or the arguments are wrong |

`bf_order_json` prints the order with every default filled in. The sweep, the
commands and the control center read this shape, so none of them repeats the
defaults:

```json
{"name": "review-gitlab-acme-billing", "file": ".../review-gitlab-acme-billing.toml",
 "description": "Code Review: review new merge requests of acme/billing (GitLab)",
 "enabled": false, "interval": "15m", "interval_seconds": 900, "timeout": "",
 "forge": "gitlab", "host": "gitlab.com", "repository": "acme/billing",
 "mode": "report", "rig": "", "reviewed_label": "ai-reviewed",
 "filters": {"authors": ["dana-dev", "erik-dev"], "labels_include": ["ready-for-review"],
             "labels_exclude": [], "target_branches": ["develop"], "paths": [],
             "skip_drafts": true, "max_changed_lines": 0},
 "caps": {"max_reviews_per_sweep": 3, "max_parallel_reviews": 1,
          "max_inline_comments": 5, "pause_after_failures": 3}}
```

`host` is always filled in, so it can be passed straight to
`bf_forge_use FORGE REPO HOST`. `timeout` is `""` when gc's default applies.

## Writing an order file

Whatever writes an order file must follow these rules. That means the
order commands (task bf-asb.2.2), the control center and MCP alike.

1. **Check before it lands.** Write the new content to a temporary directory
   under the order's real file name, and run `bf_order_validate` on it. Also
   run `bf_order_validate_dir` on the orders directory with the new file in
   it, to catch a second order for the same repository.
2. **Then rename it into place.** Copy the checked file into `orders/` under a
   name gc does not scan, such as `.review-<name>.toml.tmp` (gc reads only
   names that end in `.toml`). Then `mv -f` it onto `review-<name>.toml`. A
   rename within one directory is atomic, so gc never reads half a file.
3. **Leave `[orders]` in `city.toml` alone.** gc's `[orders] skip` and
   `[[orders.overrides]]` can change `enabled` and `interval` without touching
   the file. A review order's file is its only authority, so never point
   either of them at a `review-*` order.
4. **Removing** an order is deleting its file. gc drops it within a minute.
   Its history stays in the review history.

## How the sweep uses it

gc runs `gc bulletfarm review-sweep <name>` from the city directory, with
`ORDER_DIR` set to the directory that holds the file. The sweep reads
`$ORDER_DIR/<name>.toml` (or `<city>/orders/<name>.toml` when it is run by
hand) with `bf_order_json`. A file that fails the check fails the sweep, and
gc records the failure. A disabled order exits before contacting the forge.
Scheduled and manual sweeps for the same order take the same lock. Each
sweep checks the rig's bead store for active reviews and successful reviews
(including report-only reviews), then calls the forge interface. It applies
the metadata filters before asking for changed paths and stops when either
cap is reached.

For each eligible change the sweep creates a rig bead with the ordered
review inputs. Its metadata contains `bf.order_name`, `bf.forge`, `bf.host`,
`bf.repository`, `bf.change_number`, `bf.head_sha`, `bf.mode`,
`bf.max_inline_comments`, `bf.reviewed_label`, and `bf.review_watch` (the
lowercase forge, host and repository, joined with slashes). The sweep calls
`gc --rig RIG formula cook bulletfarm-review --attach ID` with the intake
ID, rig, workspace and installed check path as variables.
Gas City gives a v2 attachment an input convoy and stamps the durable
workflow root with `gc.var.review_bead`. A repeated sweep can find the
workflow from that field even if the previous sweep lost its reply.
An interrupted dispatch with no root reuses the existing intake bead.

The [Code Review workflow](witness.md#review-workflow) reads the intake bead,
runs triage and the selected lanes, and gates publication. When a root
closes, the sweep records `bf.review_outcome` and
`bf.workflow_id` on the intake bead and closes it. The run's state does not
wait for that: the panel, CLI and MCP read the outcome from the closed root,
also when the order is disabled or removed. A `pass` skips that
change on subsequent sweeps even if its head changes. The gate owns forge
writes and the resulting review summary (`bf.verdict`, `bf.findings_count`
and `bf.posted`).


## The last check

A sweep that finds nothing starts no run, so beads hold no trace of it. Each
sweep of either kind therefore records its own last result: when it started
and finished, whether gc ran it on the interval or a person ran it (Run now),
how many runs it started, and one short message. Automations shows it under
**Last activity** ("Checked 4m ago: nothing to start") and in full on the
rule's page; `bulletfarm order list|show`, `bulletfarm qa-order list|show`,
`GET /api/v1/review-orders`, `GET /api/v1/qa-orders` and the MCP list tools
carry the same record (`lastCheck` in JSON).

| `result` | Meaning |
|---|---|
| `started` | It started `startedRuns` runs. |
| `nothing` | It looked and there was nothing to start. |
| `limited` | `max_parallel_reviews` reviews are already running. |
| `paused` | The order paused itself after failed reviews. |
| `failed` | `message` is the reason, with credentials hidden. Runs may have started first. |
| `running` | It is in progress. |
| `interrupted` | It was stopped before it finished, for example at the order's `timeout`. `startedRuns` is then 0: runs it had started are in the run list. |

The record is one file per order, `<city>/.gc/bulletfarm/sweeps/NAME.json`,
replaced by every sweep through a rename, so it does not grow. It is derived
data: an unreadable or missing file shows as no recorded check, and the next
sweep writes it again. A sweep holds `NAME.lock` beside it until it exits;
an unfinished record whose lock is free belongs to a sweep that was killed. A
sweep that steps aside for a running one, a disabled order, a dry run
(`qa-order verify`, `review --dry-run`) and a review of one change record
nothing. An edit that changes the forge, host or repository leaves the old
record unused. Removing an order removes its record, and the next
`order create` or `remove` drops those of files deleted or renamed by hand.

gc's own order history cannot say this. In gc 1.5.1 `gc order history` returns
only when an exec order was started; its tracking bead adds `exec` or
`exec-failed`, and the reason of a failure is only in gc's event log. None
of them says whether a sweep that succeeded started anything, and a Run now
from the panel, CLI or MCP runs the sweep directly, so gc never sees it.

## Review failures and resuming an order

A failed review is eligible again on the next sweep. The sweep counts a
closed review workflow with outcome `fail`, or a failed dispatch when a
second read of the rig store confirms no workflow launched. A successful
review resets the streak. Empty sweeps, cancellations, forge read failures
and an unavailable bead store leave the streak alone. Finished attempts
are ordered by their finish time, breaking ties by bead ID.

At `pause_after_failures` the sweep uses the same validated order writer
as the CLI to set `enabled = false`. A comment records the reason alongside
that flag. `bulletfarm order list --json` includes `pause_reason` on an
automatically paused watch. The control center reads these watches through
`GET /api/v1/review-orders` and displays a banner with the reason. To try
again, run `bulletfarm order enable NAME`. This clears the banner and
starts a new failure-counting interval. Editing a paused order preserves
the pause until explicitly enabled.

## Completed review history

The Code Review panel lists completed reviews with a link to the pull or merge
request, the verdict, selected lanes, finding count and whether the gate
posted the review. Measured usage includes input, output and cache tokens.
Cost is shown in USD when every recorded response has a price. A review
without attributed responses shows unrecorded usage.

Read the same pages with `bulletfarm review-history --json` or the MCP tool
`list_review_history`. The HTTP endpoint is `GET /api/v1/review-history`.
Use `limit` (1–100, default 50) and `offset` (default 0) to paginate.

The importer reads `bf.review_lanes` as a JSON array of lane names on the
closed intake bead alongside the gate's verdict, findings count and posting
status. It follows `bf.workflow_id` to the workflow root's
`gc.input_convoy_id` to total the corresponding transcript records.

## Run one review now

Use **Runs → New run → Code Review** to choose an existing automation and a
PR/MR, **Review a change…** in a Code Review rule's menu under
**Automations → Rules** (Preview is free; Start review spends tokens), the MCP
tool `dispatch_review`, or the CLI. The New run flow creates no automation. A
URL selects the automation by forge, host and repository. A change number needs the
order name.

```bash
bulletfarm review https://github.com/example/widgets/pull/7
bulletfarm review --order review-widgets 7 --force
bulletfarm review --order review-widgets --dry-run --json
```

A named change can be reviewed outside the schedule, including while the
watch is disabled. Naming the change selects it directly. The change must
be open, and the watch's parallel cap still applies. A started review prints
its run ID (`runId` in JSON), the review bead that `bulletfarm show`, `get_run`
and the panel open; `workflowId` is gc's workflow root, not a run.

A request that would repeat a review is skipped, and its reason and `existing`
name that run: an active review of the change (at any head), else a finished
or canceled review of the change's current head, else a finished review of an
earlier head, else the change's reviewed label. `existing.active` and
`existing.sameHead` tell them apart. Use force to review a finished, canceled
or labeled change again; the panel confirms it in a dialog first. An active
review always prevents a duplicate, even with force: wait for it, or abort it.
When the change has a new head, the forced review checks the earlier findings and
reviews what changed since; add `--full` to review the whole change again
([A review after an earlier one](witness.md#a-review-after-an-earlier-one)).
A failed review does not count: the next request, or the automation's next
sweep, reviews the change again.
Previewing an entire order checks its enabled state, filters and caps and
returns eligible changes without creating a review. Previewing one change
reports whether the explicit request would start.
