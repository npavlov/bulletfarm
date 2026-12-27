# Project profile

The rig keeps its build and verification instructions in
`.bulletfarm/profile.toml`. Store it with the project so that a worktree
sees the profile for the revision it checks. The profile lists the project's
languages, names areas of the repository and records the commands the
project uses. Each rig supplies its own commands.

```toml
schema = 1
languages = ["Go", "Markdown"]

[surfaces]
service = ["service/**", "checks/service/**"]
manual = ["manual/**"]

[commands]
install = "./scripts/fetch-dependencies --locked"
build = "./scripts/build"
test = "./scripts/check --all"
lint = "./scripts/inspect"
```

| Field | Value |
|---|---|
| `schema` | Integer format version. The current version is 1. |
| `languages` | A list of distinct, nonempty language names. Use an empty list for a rig without source languages. |
| `[surfaces]` | At least one named area. Each bare key names an area and maps to a nonempty list of distinct paths or globs relative to the repository root. For example, `service/**` covers files beneath `service/`. |
| `[commands]` | Shell command strings run from the worktree root. Supported keys are `install`, `build`, `test`, `lint`, `typecheck`, `format`, `start` and `stop`. Omit operations the rig does not provide. Keep the table even if it is empty. |
| `[final_checks.NAME]` | Optional. An integration or contract check the final gate runs on the whole run branch, with its prerequisites. See [Final checks](#final-checks). |

A worktree starts with tracked files only. `install` puts the project's
dependencies there, from the lockfile: `install = "npm ci"`. It runs once
before each set of checks, so a change to the lockfile is always picked up, and
before the local build starts. A failed install fails the checks. The directory
it writes to must be ignored by git. Leave it out when the project's tools
fetch what they need by themselves.

Use bare keys, table headers, quoted strings and arrays of quoted strings.
The reader accepts comments, single- or double-quoted strings, multiline
arrays and trailing commas in arrays. It reports duplicate definitions,
unknown keys, unsupported versions and invalid values. Surface paths may
contain spaces and wildcards. Absolute paths, empty path components and
`.` or `..` components are invalid.

From the pack checkout, run the schema checker or print the parsed profile:

```bash
bash lib/profile.sh validate /path/to/rig/.bulletfarm/profile.toml
bash lib/profile.sh json /path/to/rig/.bulletfarm/profile.toml
```

The shell functions `bf_profile_validate FILE` and `bf_profile_json FILE`
provide the same operations to gates and setup commands. Both return 0 on
success, 1 for an invalid profile and 2 when the file is unavailable or
the checker cannot run. Reading a profile leaves every command as data.

## Setup scout

The setup scout is a rig-scoped agent on the cheap tier. Its assignment
identifies an inspection worktree, a draft profile outside that worktree
and a receipt path. Discovery uses the project's tracked CI definitions,
manifests, scripts and instructions. The scout records the source and
required executables for each proposed command in its receipt.

The scout accounts for every verification command the project's CI runs, so a
lint or security scan is known before the draft is published instead of after
it. Each one becomes a regular command, becomes a [final check](#final-checks)
(a static security analysis or vulnerability scan usually does), or is named
in the receipt's `left_out` with its command, the CI file that runs it and the
reason: it needs a credential only the CI has, checks a published artifact, or
already fails on the current commit, which the scout reports first. It also
names tests a command would skip in silence, and proposes no check whose
prerequisite a fresh worktree cannot have or that replaces shared local names,
such as a fixed image tag. `bulletfarm profile show`, the panel's
Project tab and MCP `get_project_profile` (`discovery.left_out`) list what was
left out, and what the scout says about its proposal (`discovery.summary`), such
as tests that already fail or skip themselves. A person decides whether to add any of it before approving. A
profile approved earlier is not changed; run `bulletfarm profile discover` to
have the CI read again.

```bash
bash lib/profile.sh tools DRAFT WORKTREE RECEIPT
```

This check reads the draft, checks shell syntax, verifies that evidence comes
from files tracked in the worktree, requires the `left_out` list and looks up
the declared executables where the city's gates look for them.
A missing program or missing source returns 1. The check leaves the rig
and its approved profile untouched.

## Verify the proposed commands

`bash lib/profile.sh verify DRAFT WORKTREE REPORT [CITY]` snapshots the draft,
checks out the current commit of the supplied worktree in a fresh detached
worktree and runs the declared commands there, in
[the environment of a gate](#the-environment-of-a-gate) of the city (without
CITY, the one around the session). Install runs first, then build
and checks, followed by start and stop. Command output goes to stderr. The report is
published as JSON and gives the draft's SHA-256, the tested commit and each
command's text, observed outcome, duration in milliseconds and exit code.

A foreground start command still alive after one second is recorded as
`running` with a null exit code. It remains available for the stop command.
The local build's health command is repeated until it passes, the start command
fails or the time limit ends.
The verifier cleans up process groups and removes the disposable worktree.
Other commands time out after 300 seconds each. Set
`BULLETFARM_VERIFY_TIMEOUT` to a positive number of seconds to change this.
The checker returns 1 when a command fails or times out and records the
remaining commands too. Before each command it writes
`profile verification: running NAME: COMMAND` to stderr, and at the end
`profile verification: passed` or the failure reason. The scout saves the report beside its draft as
`<draft>.verify.json` for a person to inspect.

A command that fails runs once more in the environment the verification was
started from. When it passes there, the failure reason says that only the
gates' environment is the cause. The profile still does not pass: make what the
command needs available to gates, or name it in the command.

A verification that is killed cannot remove its worktree. The next one of the
same rig removes it, with its directory under `/tmp`.

### The environment of a gate

gc runs a gate with `HOME` set to the city, a `PATH` of its own and only
`TMPDIR`, `GC_*` and `BEADS_*` from its environment. That `PATH` is not the
operator's and not the supervisor's: gc 1.5.3 puts together the folders of `bd`,
`gc`, `dolt` and `jq` and adds `/usr/local/bin:/usr/bin:/bin`. A tool in
`~/go/bin`, `~/.cargo/bin` or a version manager's folder is not on it.

The city therefore keeps the operator's `PATH` in
`<city>/.gc/bulletfarm/gate-path`, and one file decides for all
(`lib/gate-env.sh`): every installed gate reads it when it starts and puts it
before gc's own, and verification, the scout's tool check and preflight use the
same `PATH`. These commands write it, each putting the folders of the shell it
runs in first and keeping the ones recorded before; folders that are gone are
dropped:

- `bulletfarm init` and `bulletfarm rig add`;
- `bulletfarm upgrade-city`;
- `bulletfarm profile verify`. From the panel or MCP the shell is the control
  center's service, with the `PATH` its unit [recorded](service.md#path).

In a city made by an earlier version the first gate installed after the upgrade
writes it. So after installing a tool in a new folder, run
`bulletfarm profile verify` from a shell that finds it; gates installed before
find it too.

`HOME` stays the city. A tool that keeps its state in the operator's home (a
version manager's selected version, a language's user library) does not find it
in a gate, and verification says so. Name the location in the command, with the
variable the tool has for it. That ties the profile to this machine, so the
warning below appears.

#### Paths of this machine

The profile is committed. A command that names your home, the city, the rig's
checkout or another place of this machine publishes that path with the file, and
fails for everyone else. `profile show`, `verify` and `approve`, preflight's
`profile-paths` line, the panel and MCP (`local_paths`) name the command and the
path. It is a warning: nothing is refused. Name the program alone and run
`bulletfarm profile verify` from a shell that finds it, which adds its folder to
the `PATH` of gates, or use a path inside the repository.

Preflight's `gate-programs` check fails, and dispatch refuses, when gates do not
find a program an install, build, lint, typecheck or test command starts, or one
the scout listed for that command. When a gate meets one anyway, the command
exits 127, or a build tool or script reports it at the end of its output. The
gate then names the program and stops the step for a person: no further attempt
starts, because an agent cannot install it.

The gates require a clean worktree after the project's commands, so
verification does too. After each command the checker reads
`git status --porcelain --untracked-files=all` in the disposable worktree.
Each command's `dirty` list names the paths it created, modified or deleted,
including a further change to an already changed file. A command that leaves
files behind fails verification even when it exits 0. Ignored files do not
count. The report's top-level `dirty` lists every changed path once all
commands and their processes have ended. `failure` gives the reason in one
sentence, for example `build left changes in the worktree: out/tool`, and
is null when verification passes. The same sentence goes to stderr. A build
that writes its output into the tree must write it to an ignored path, or
the project must ignore that output in its `.gitignore`.

## Review and confirmation

Setup shows the initial draft. If the rig has a commit and no existing
profile, setup assigns discovery to the rig's scout. Start the city for
queued discovery to run. The scout reads a detached inspection worktree.
Its draft, receipt and verification report stay in the city's
`.gc/bulletfarm/profiles/<rig>/` directory. For an empty repository, run
`bulletfarm profile discover` after the first commit.

```bash
bulletfarm profile show
bulletfarm profile edit
bulletfarm profile verify
bulletfarm profile approve
```

Use `edit --file PATH` to import an edited TOML draft. `show` lists each
command's outcome and the paths it left changed, followed by the failure
reason. Approval requires a passing report for the displayed bytes and the
rig's current commit. Approval installs the profile in the local rig.
Commit `.bulletfarm/profile.toml` so runs check out those instructions.

`show --json` is the document the panel and MCP read:

| Field | Value |
|---|---|
| `state` | `confirmed` when gates run the displayed bytes, otherwise `draft`, `awaiting scout` or `initial draft`. |
| `source` | Where the displayed profile comes from: `draft`, `scout`, `installed` or `template`. |
| `profile`, `profile_sha256` | The displayed bytes and their digest. |
| `parsed`, `invalid` | The validated profile, or why it is invalid. |
| `verification` | The report for exactly the displayed bytes, or null. |
| `confirmed` | The profile and digest gates run, or null. |
| `rig_revision` | The rig's current commit. |
| `verification_run` | The latest verification: `running`, the digest it checks, `started_at` and the end of its `log`. |
| `local_paths` | The commands that name a [path of this machine](#paths-of-this-machine), each with its `name`, `command` and `path`. |
| `discovery` | The scout's assignment, whether its proposal is ready, `summary`: what the scout says about it, and `left_out`: the CI verification commands it did not propose, each with its source and reason. Absent when the receipt does not say. |

`edit` and `approve` accept `--if-sha256 DIGEST` and refuse when the
displayed profile no longer has that digest, so a person approves the bytes
they read. `verify --background` starts the verification in its own process
group and returns at once; its output goes to the log that `show` reports.
A foreground `verify` writes the same log while it prints the output. One
verification runs at a time, and `show` and `edit` stay available while it
does. With `--json`, `edit`, `approve`, `discover` and `verify --background`
print the `show --json` document with a `message`.

The control center's Settings › Project tab shows the profile as tables of
languages, areas and commands, the verification results with each command's
outcome, duration and left-over paths, and the log while it runs. It edits
the draft as a form or as TOML; switching between them keeps the edits. The
form includes the local build: start and stop commands, the ready check
(`environment.health`) and the address (`environment.url`). It confirms
before approval and discovery. A run's Local build tab offers Start only
when the confirmed profile describes a local build, and otherwise links to
Settings › Project.
The MCP tools are `get_project_profile`, `edit_project_profile`,
`verify_project_profile`, `approve_project_profile` and
`discover_project_profile`.

For normal runs, source `lib/profile.sh` and call
`bf_profile_confirmed_json CITY RIG_NAME WORKTREE`. It compares the profile
in the assigned worktree to the hash confirmed by the operator and parses
those bytes. Missing or changed profiles require review. Schema validation,
scout checks and explicit verification can read a proposed profile during
setup.

### Runs keep the profile they started with

Dispatch checks that the run's pinned starting commit carries the confirmed
profile, then records that digest on the run as `bf.profile_sha256`. The
run's worktrees check out the profile from that commit. Approving a changed
profile later applies to runs dispatched afterwards; a run in progress keeps
building and checking with the profile it started with:

- `bf_profile_confirmed_json` accepts the worktree's profile when its digest
  is the one confirmed now, or the one recorded on the run that owns the
  worktree. The run is named by the worktree's branch:
  `bulletfarm/run-RUN` for the run checkout, `bulletfarm/unit-RUN/UNIT` for a
  unit's. Gates, design checks, the local build and agents calling
  `lib/profile.sh` all use it, so they agree.
- A worktree whose profile matches neither is refused, naming the digest the
  run started with. To bring a newly confirmed profile into a finished run,
  commit and push it to the target branch, then
  [update the run](worktrees.md#update-a-run-from-its-target-branch)
  (`bulletfarm update RUN`). The run keeps that profile from then on, and its
  update record keeps the digest it had before.
- Manual QA of a finished feature records the feature's digest on the QA run,
  because it builds the feature's published commit.
- Runs dispatched before digests were recorded accept only the profile
  confirmed now.

The panel's approve dialog, `bulletfarm profile approve` and the
`approve_project_profile` MCP tool say the same: new runs use the approved
profile, runs in progress keep theirs.

## Checks for a single surface

A rig may specify a complete set of checks for one area:

```toml
[surface_commands.service]
test = "./scripts/check-service"
lint = "./scripts/inspect-service"
```

The table name must match an area in `[surfaces]`. Its optional keys are
`build`, `test`, `lint`, `typecheck` and `format`. The scout's evidence and
verification report identify them by their full names, for example
`surface_commands.service.test`. Setup verifies the scoped commands too.

For unit checks, pass **all changed paths**, including both ends of a rename:

```bash
bash lib/profile.sh checks CITY RIG_NAME WORKTREE service/one checks/service/two
bash lib/profile.sh run-checks CITY RIG_NAME WORKTREE service/one checks/service/two
```

When every path belongs to exactly one common surface with its own table,
only that table supplies checks. A change spanning several surfaces, a path
with overlapping or missing ownership, or a full-branch check with no paths
uses the global verification commands. For a check kind without a global
command, the full check uses the available surface commands of that kind.
Identical command strings run once. Both commands require the confirmed
profile from the worktree. The check set includes install, when the profile has
it, and build, lint, typecheck and test. Formatting and environment start/stop remain separate operations.
`run-install CITY RIG_NAME WORKTREE` runs the install command alone.

### How the unit gate reports a result

The unit formula routes each attempt to the rig's Hand pool. The gate loads
the unit bead through the iteration's workflow root and its drain member.
It checks the assigned branch, then runs the confirmed commands for the
planned files and the paths actually changed since the unit's base commit.
The gate closes the unit bead after a pass.

| Result of the attempt | Meaning | Next action |
|---|---|---|
| `pass` | Checks ran and passed. | The unit can proceed. |
| `fail` | A project check failed or the Hand left uncommitted changes. | The same Hand pool gets the failing output, up to three attempts. |
| halted | A command needs a [program gates do not find](#the-environment-of-a-gate). | The step stops for a person; no attempt follows. |
| `error` (exit 75) | The gate could not read its inputs, or an outage outlasted the gate's waiting. | Like `fail`: the attempt is used. |
| halted | The gate was not done shortly before the formula's 30-minute deadline. It stopped its checks. | The step stops for a person; no attempt follows. `bulletfarm resume RUN` continues it. |

Gas City 1.5.1 counts every run of the check that does not pass as a used
attempt, whatever its exit code. A gate therefore waits out a short outage
itself.

### When a gate does not run a check again

A run has several gates, and some look at files an earlier one already checked:
a Tester or a repeated attempt that changed nothing, a resumed publication. Such a gate takes over the earlier pass of build, lint, typecheck
and test. All of this has to be the same:

- the run, and the pass is not older than six hours;
- the checkout and its git tree, with nothing uncommitted: one changed byte runs
  the checks, and so does the integrated code in the run's own checkout;
- the confirmed profile and the text of the command;
- the gate's `PATH`, `HOME` and `TMPDIR`.

The checks are taken over together or not at all, because one may use what
another left in the checkout. `install` always runs: what it fetches is in no
commit. The build runs again too when the profile declares final checks, which
may need its output. A check that failed, was interrupted, or ran in a gate
that Gas City cut off is never taken over.

The gate's output says for each check that it was `not run again`, when it
passed and in which attempt's gate. For the final gate the run's Verification
tab, `bulletfarm show`, `get_run` and the draft's Verification section say it
too.

Three things are not part of the comparison: git-ignored files of that checkout, a tool updated
on the host without a new `PATH`, and services a check reaches. That is why a
result counts for one run and six hours only, and why
[final checks](#final-checks), which are there to look outside the tree, run
every time unless the profile sets `reuse = true` for one.

Only gates keep and use results, in `<city>/.gc/bulletfarm/check-results/`; the
checks an agent runs itself do not count. To have every check run once more,
delete the run's file there.

### When the forge or the bead store does not answer

A gate that cannot reach the forge, origin or gc's bead store repeats the call
that failed, with pauses from 5 up to 60 seconds, for at most a third of the
check's timeout (10 minutes of a 30-minute gate) and never in its last tenth.
The project's checks do not run again and no agent works. Only calls whose
repetition changes nothing more are repeated: reads, writes of the same values,
the push of the same commit to the run's branch, and opening the draft, of
which the forge allows one per branch. A refusal is not an outage: an HTTP 4xx
answer, a login or setting a person must fix, and a commit origin rejected end
the gate at once, as before.

Meanwhile the run says what it waits for in the panel, `bulletfarm show`,
`bulletfarm status` and MCP, for example "The forge: the integrate gate tries
again until 14:05 UTC. HTTP 502 on ..." (`nextAction.outage`). The gate keeps
this in `<city>/.gc/bulletfarm/gate-waits/` and removes it when it ends. The
attempt's record counts the repeated calls (`bf.gate_infra_retries`) and its
output says how long the gate waited. If the outage lasts longer, the attempt
ends as `error`.

## Final checks

Some checks need more than the source tree: integration tests against a
database in a container, an API contract linter, a service emulator. The
unit gates do not run them. A rig declares each one as a final check, which
the final gate (integrate, or Solo/Tester in the direct flow, and the
publication step `bulletfarm resume` cooks) runs on the whole run branch
after the regular checks pass and before it pushes:

```toml
[final_checks.integration]
command = "./scripts/integration-tests"
requires = ["./scripts/runtime-ready"]
verifies = "Database migrations, constraints and concurrent writes"

[final_checks.contract]
command = "./scripts/api-contract"
requires = ["./scripts/runtime-ready"]
verifies = "The HTTP API matches its published contract"
advisory = true
```

| Key | Value |
|---|---|
| `command` | Required. The check, run from the worktree root. |
| `requires` | Prerequisite commands. The check can run on a host where each exits 0 within 60 seconds (`BULLETFARM_PREREQUISITE_TIMEOUT`). Use a readiness command the project already has. Omit for none. |
| `verifies` | What the check verifies, in a short phrase. The draft PR/MR and the run's verification state it. |
| `advisory` | `true` lets the final gate skip the check when its prerequisites do not hold. Default `false`. |
| `reuse` | `true` says the result depends on nothing but the tree, so that [an earlier gate's pass](#when-a-gate-does-not-run-a-check-again) may stand for it. Default `false`: the check runs every time. |

The names are the table names; reports and evidence call a check
`final_checks.NAME`. Commands and prerequisites come from the profile only;
Bullet Farm knows nothing about the runtime behind them.

The final gate runs in [the environment of a gate](#the-environment-of-a-gate),
so a prerequisite must hold there.
`bulletfarm preflight` runs every final check's prerequisites the same way,
from the rig checkout, and prints a `final_checks.NAME` line for each: a
required check that cannot run fails preflight, an advisory one passes and
says it will be skipped.

What the final gate does:

1. Before any check runs, it runs the prerequisites. A required check whose
   prerequisites do not hold is a setting to fix: the gate stops the step for
   a person (no retry, no tokens spent), names the prerequisite and the
   `advisory` setting, and pushes nothing. Make the prerequisite available,
   then `bulletfarm resume RUN` publishes the verified revision. Marking the
   check advisory applies to runs dispatched after you approve that profile.
2. It runs the profile's regular checks, then each final check whose
   prerequisites hold. An advisory check whose prerequisites do not hold is
   recorded as skipped.
3. A required final check that fails rejects the attempt, as a failing
   regular check does, and the same agent works again. An advisory check
   that fails is recorded as failed and does not block publication.

### What the run verified

The gate records the commands it ran on the run (`bf.verification`): each
command, what a final check verifies, its result (`passed`, `failed` or
`skipped`), its exit code, why it was skipped or
[not run again](#when-a-gate-does-not-run-a-check-again), each acceptance
criterion, and the scenarios Testers left to Manual QA. The run's Verification tab,
`bulletfarm show` and the MCP tool `get_run` (`verification`) show that list.

Receipts name the commands and tests that verified each criterion
([roles](roles.md#what-verified-each-criterion)). The gate joins them with the
results of the commands it ran itself and records one state per criterion:

| State | When |
|---|---|
| verified | Every command the receipts name for it passed. A command the final gate ran counts with that result; another one with the result in the receipt. |
| left to Manual QA | A Tester reserved it, a command named for it failed, was skipped or did not run, or no command covers it. The reason says which. |
| not recorded | No receipt says what verified it: receipts written before they carried the mapping, or an agent that left it out. |

A full run lists the criteria of every unit in the design, each from the
latest round that built the unit. A direct run lists Solo's and the Tester's.

The draft description gets a `## Verification` section with each command and
its result, each criterion and its state, and the final checks that did not
pass as left to Manual QA. Every publication, a rework included, refreshes
that section and nothing else. Two invisible comments delimit it:

```
<!-- bulletfarm-verification -->
...
<!-- /bulletfarm-verification -->
```

- Text outside the section is kept byte for byte. From the first heading
  someone added inside it, the text moves below the section.
- A section written before the markers existed is recognized by the gate's own
  lines. A description without the section gets one at its end.
- The gate reads the description after the push and sends it back whole in one
  request. A forge that fails at either leaves it unchanged; the gate repeats
  both while it waits for the forge, so an edit made meanwhile is kept.
- A change that is ready for review is refreshed too and stays ready. One that
  merged or closed before the push refuses the rework; one that merged during
  it keeps the section it was merged with.

Profile verification runs a final check's prerequisites first. When they do
not hold on the setup host the report records the check as `unavailable`
with the reason, and verification does not fail on it; a final check that
runs and fails, or leaves changes, fails verification like any command. The
scout proposes final checks the project's CI or scripts evidence, never
marks one advisory, and its tool check does not require their programs on
the setup host.

## Run an isolated local build

A rig with a local build can opt into run environments with its existing
`commands.start` and `commands.stop` plus an `[environment]` table:

```toml
[commands]
start = './scripts/serve --host "$BF_ENV_HOST" --port "$BF_ENV_PORT" --data "$BF_ENV_DATA"'
stop = './scripts/stop --data "$BF_ENV_DATA"'

[environment]
health = './scripts/check-ready "$BF_ENV_URL"'
url = 'http://127.0.0.1:{port}/'
```

The URL template accepts HTTP or HTTPS on `127.0.0.1` with the literal
`{port}` and an optional path. A start, health or stop command receives
`BF_ENV_HOST`, `BF_ENV_PORT`, `BF_ENV_DATA`, `BF_ENV_RUN` and the
expanded `BF_ENV_URL`. Start uses the assigned address and stores its
mutable files or isolated database under the assigned data directory.
Health exits zero when the build is ready. Stop releases resources
belonging to this instance. Setup verifies these commands with a scratch
port and data directory. A start command that stays in the foreground is
ended with its processes after `stop`, so `stop = "true"` is enough for it.
Health is one quick check, for example `curl -fsS "$BF_ENV_URL"`: it has two
seconds to answer and is repeated until it passes. The profile's `install`
command runs before start and has 10 minutes; the build then has 5 minutes to
become healthy, with everything the start command does first. A start command
that exits with an error ends the attempt at once. `bulletfarm env start` waits
for the result. The panel and MCP show `starting` meanwhile, and AI Manual QA
writes its plan while a slow build is still starting. The scout
proposes this table for a project that serves a user interface or an API. Leave
it out for rigs without a local preview; AI Manual QA then refuses to start.
