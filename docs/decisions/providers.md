# Providers, harnesses and model tiers

Status: accepted. Verified against gc 1.5.1, bd 1.3.4, Claude Code 2.1.336 and
Codex CLI 0.169.0. Claude tier mapping revised 2026-12-09 (bf-gjb), model ids
checked with Claude Code 2.1.340. Reasoning effort per tier added 2026-12-09
(bf-aq3), verified with Claude Code 2.1.340 and Codex CLI 0.174.0.
`standard` and `cheap` moved from Opus 5.5 and Sonnet 5.5 to Opus 5.6 and Sonnet
5.6 on 2026-12-21 (owner decision), model ids checked with Claude Code 2.1.354.
Measurements below that name a 5.5 model were taken before that.

## Decision

1. **Agents name a tier, never a model.** The tiers are `strong`, `standard`
   and `cheap`. An agent writes `option_defaults = { model = "<tier>" }` in its
   `agent.toml`.
2. **One file maps tiers to models: the city's `providers.toml`.** Its template
   is `city/providers.toml`; `city/create.sh` copies it into every new city and
   `city.toml` includes it. A city can therefore move to a new model without a
   pack release, and the pack ships sensible defaults.
3. **Two harnesses, both built on gc's built-in presets.** `[providers.claude]`
   and `[providers.codex]` keep everything from `builtin:claude` and
   `builtin:codex` and replace only the `model` option.
4. **The default harness is chosen at setup** (`create.sh --harness`) and
   written to `[workspace] provider`. A single agent moves to the other harness
   with a `[[patches.agent]]` block in `city.toml` (an example is commented in
   the template). Its tier keeps its meaning on the new harness.
5. **The pack, not gc, validates tiers.** `lib/tiers.sh` checks that every
   harness maps exactly the three tiers, that the tier default is a tier, and
   that every agent names a tier. `gc bulletfarm preflight` and the tests run
   it.
6. **Claude tiers: Opus plans, reviews and implements, Sonnet assists.
   Fable and Haiku are not used.** The template maps `strong` and `standard`
   to Opus 5.6 (`claude-opus-5-6`) and
   `cheap` to Sonnet 5.6 (`claude-sonnet-5-6`). The Codex mapping is
   unchanged. See "Claude tier mapping" below.
7. **Reasoning effort is part of the tier, set in the same file.** Each tier
   starts its sessions with an explicit effort: `strong` high, `standard`
   high, `cheap` medium, on both harnesses (owner decision, 2026-12-09). A
   role that needs another effort names it in `option_defaults.effort`, in
   the pack's `agent.toml` or a city patch. The operator's own harness
   settings never apply to an agent. See "Reasoning effort" below.

## How the tier table works in gc

```toml
[providers.claude]
base = "builtin:claude"
options_schema_merge = "by_key"

[[providers.claude.options_schema]]   # 1: drop the built-in model list
key = "model"
omit = true
...

[[providers.claude.options_schema]]   # 2: the tiers are the only choices
key = "model"
default = "standard"
choices = [ { value = "strong", flag_args = ["--model", "claude-opus-5-6"] }, ... ]
```

- With `by_key`, an `omit = true` entry removes the inherited option; a second
  entry with the same key is then added fresh. The resulting option has only
  the tier choices and no `flag_template`, so it is closed: a value that is
  not a tier renders no `--model` flag at all.
- `omit` also removes `model` from the provider's `option_defaults`. A model
  default written there is ignored, which is how gc's own helper agents (the
  bead-store maintenance pool) first launched with no `--model` at all. The
  default tier is therefore the option's `default`; `lib/tiers.sh` refuses a
  `model` key in `option_defaults`.
- gc 1.5.1 does **not** reject an unknown option value at config load:
  `gc config show --validate` passes with `default = "strnog"` or an agent
  naming `opus`. That is why the check lives in the pack.

Verified live under the first mapping (strong = Opus, standard = Sonnet,
cheap = Haiku; scratch city, supervisor-managed, then unregistered): an
`implementer` (then tier `cheap`) launched as
`claude --dangerously-skip-permissions --effort max --model claude-haiku-5-5 ...`,
claimed a bead routed to `<rig>/bulletfarm.implementer`, did the work and
closed it. After the schema default was added, the maintenance pool launched
with `--model claude-sonnet-5-5` (tier `standard`).

The model ids were checked by a one-line non-interactive call to each:
`claude -p --model <id>` for `claude-fable-5-2`, `claude-opus-5-6`,
`claude-sonnet-5-6` (current mapping); `codex exec --model <id>` for
`gpt-5.6-sol`, `gpt-5.6-terra`, `gpt-5.6-luna`.

## Reasoning effort

Before bf-aq3 every agent inherited gc's built-in effort option: `--effort
max` for Claude Code and `-c model_reasoning_effort=xhigh` for Codex,
whatever its tier, and a session could also pick up the operator's own
settings. Cost and latency were not controlled.

| Tier | Effort | Claude Code | Codex CLI |
|---|---|---|---|
| `strong` | high | `--effort high` | `-c model_reasoning_effort=high` |
| `standard` | high | `--effort high` | `-c model_reasoning_effort=high` |
| `cheap` | medium | `--effort medium` | `-c model_reasoning_effort=medium` |

How it is wired in `providers.toml`, per harness:

- Each tier's `flag_args` carry the model **and** the effort, so a role's
  effort follows its tier wherever it runs, and gc's title generation (which
  uses the `cheap` tier's flag_args) runs at the cheap effort too.
- An `omit = true` entry drops gc's built-in `effort` option and with it the
  built-in default (`max`, `xhigh`), which would otherwise be rendered for
  every agent.
- A second `effort` option, declared **after** the model option and with no
  default, is the per-role override: values `low`, `medium`, `high`, `xhigh`,
  `max`, rendered as `--effort <level>` or `-c model_reasoning_effort=<level>`.
  gc renders options in declaration order, and both CLIs take the last value
  they are given, so a role's override follows and beats its tier's effort.
  The option is closed: a value it does not offer renders nothing (the tier's
  effort stays), which is why it offers every level and `lib/tiers.sh` checks
  the levels an agent names.
- `[providers.claude] env = { CLAUDE_CODE_EFFORT_LEVEL = "" }`. gc 1.5.1 copies
  `CLAUDE_CODE_EFFORT_LEVEL` from its own environment into every session
  (`internal/processenv`), and Claude Code prefers that variable to
  `--effort`. The provider's env layer comes after that copy; an empty value
  reaches the session as unset.

A role override, for every harness at once (the template's last block shows
it commented):

```toml
[[patches.agent]]
dir = "example"
name = "bulletfarm.tester"
option_defaults = { effort = "medium" }
```

`gc bulletfarm preflight` prints one `role` line per role with the harness,
tier, model and effort a new session starts with, resolved through
`gc config show --json` so city patches count (`--json`: a `roles` array).
Its `effort` check fails when a role resolves no model or effort. The operator's
user settings cannot change it: agents do not load them (see "Isolation").
`lib/tiers.sh` refuses a tier without exactly one valid effort, a built-in
effort option left in place, an override declared before the model option or
given a default, a missing level, an `effort` in a provider's
`option_defaults` (pruned by `omit`, so ignored), and a missing Claude pin.

Verified (Claude Code 2.1.340; each request's effort read from the session
transcript, where Claude Code records `output_config.effort`):

| Launch | Effort sent |
|---|---|
| `--model claude-opus-5-5`, operator `modelSettings` effort `high` | high (the operator's setting) |
| `--model claude-opus-5-5 --effort low`, same settings | low |
| `--effort high`, `--settings '{"effortLevel":"low"}'` | high |
| `--effort high --effort low` / `--effort low --effort high` | low / high (last wins) |
| `--effort low`, `CLAUDE_CODE_EFFORT_LEVEL=max` in the environment | max |
| `--effort low`, `CLAUDE_CODE_EFFORT_LEVEL=` (empty) | low |
| `--effort high`, `--settings '{"env":{"CLAUDE_CODE_EFFORT_LEVEL":"low"}}'` | low |
| `--effort low`, `CLAUDE_CODE_EFFORT_LEVEL=auto` | none (the model's default) |

`CLAUDE_EFFORT` is not read by Claude Code. Codex CLI 0.174.0: `codex exec -c
model_reasoning_effort=high -c model_reasoning_effort=low` reports `reasoning
effort: low` (last wins, and the reverse order reports high) over the
operator's `model_reasoning_effort` in `~/.codex/config.toml`; it accepts
`xhigh` and `max`. Codex records each turn's effort in the rollout's
`turn_context`.

gc 1.5.1, in a supervisor-managed scratch city whose `[providers.claude]`
`command` was a script recording its arguments and environment: the Architect
launched with `--model claude-fable-5-2 --effort high`, the Integrator with
`--model claude-sonnet-5-5 --effort medium`, gc's own maintenance pool with
`--model claude-opus-5-5 --effort high` (the default tier), and a Tester
patched to `effort = "low"` with `--model claude-opus-5-5 --effort high
--effort low`; no `--effort max` appeared. With `CLAUDE_CODE_EFFORT_LEVEL =
"max"` in `[workspace] env`, the session received `max` without the provider
pin and no such variable with it.

### Adopting effort in an existing city

A city keeps the `providers.toml` it was created with, and its preflight
fails the `tiers` check until the file has the effort settings. Either copy
the rendered template over it (see "Adopting the mapping" below; this also
takes the current model mapping), or edit `<city>/providers.toml` by hand:

1. In `[providers.claude]`, after `option_defaults`, add
   `env = { CLAUDE_CODE_EFFORT_LEVEL = "" }`.
2. In both `[providers.claude]` and `[providers.codex]`, after the existing
   `omit = true` model entry, add an entry that drops gc's effort option:

   ```toml
   [[providers.claude.options_schema]]   # [[providers.codex.options_schema]] for Codex
   key = "effort"
   omit = true
   label = "Effort"
   type = "select"
   default = ""
   choices = []
   ```

3. Append the effort to each tier's `flag_args`: `"--effort", "high"` (strong,
   standard) and `"--effort", "medium"` (cheap) for Claude Code;
   `"-c", "model_reasoning_effort=high"` / `"-c",
   "model_reasoning_effort=medium"` for Codex.
4. After each harness's "Model tier" entry, add the "Effort override" entry
   from `city/providers.toml`.

Then run `gc --city <city> bulletfarm preflight` and read the `role` lines.
The control center shows what a running session actually uses: Agents lists
each session's model and effort, recorded from its transcript or else read
from its launch command, and Guzzoline groups and filters spend by the
recorded effort (`docs/guzzoline.md`, "Reasoning effort").
Sessions already running keep their effort; new sessions start with the
configured one. A `[[patches.agent]]` block in the included
`providers.toml` applies like one in `city.toml`.

## Isolation from the operator's own setup

Status: accepted 2026-12-16 (bf-1rk.3.29). Until then an agent loaded whatever
the operator had configured in Claude Code. In live runs that was 215 MCP tools,
among them account connectors that read and send mail, in unattended sessions
that read untrusted changes; hooks and notes of earlier sessions as well.

`[providers.claude]` therefore has:

```toml
env = { CLAUDE_CODE_EFFORT_LEVEL = "", CLAUDE_CODE_DISABLE_AUTO_MEMORY = "1" }
args_append = ["--setting-sources", "project", "--strict-mcp-config"]
```

- `--setting-sources project`: no user or local settings, and with them no user
  hooks, plugins, skills or settings `env`. gc's own hooks still work, because
  gc passes them with `--settings`. It does not keep `~/.claude/CLAUDE.md` out
  of a rig or city under the home directory; see "Instruction files" below.
- `--strict-mcp-config`: no MCP servers but those the role's option adds, and no
  account connectors. The rig's `.mcp.json` is not loaded either.
- The memory variable: Claude Code's notes of one session do not reach another.

A role's tool is an option, like its effort. `browser = "playwright"` in
`agents/manual-qa/agent.toml` renders `--mcp-config` with a pinned server.

Measured with Claude Code 2.1.348, Sonnet, an empty directory, one operator's
setup: 38.9k tokens of context before the first answer without the flags, 19.5k
with them; 215 MCP tools without, none with. `tests/pipeline/agent_launch_test.sh`
checks what gc really launches.

What this does not do: agents still run as the operator's user, with their files
and command-line logins. Claude Code's own login keeps working. A login helper,
provider or proxy that lives in `~/.claude/settings.json` does not reach agents:
put the variables in `env` above. Codex still reads `~/.codex/config.toml`.

### Instruction files from outside the rig

Status: accepted 2026-12-22 (bf-1rk.3.43). Claude Code reads `CLAUDE.md`,
`AGENTS.md`, their `.claude/` variants and `.claude/rules` in the working
directory and in every directory above it
([documentation](https://code.claude.com/docs/en/memory.md)), and counts them all
as project files. For a city or rig under the home directory that includes the
operator's `~/.claude/CLAUDE.md`. Such a file also hides the `AGENTS.md` of a rig
that has no `CLAUDE.md`.

The documented setting `claudeMdExcludes` leaves files out by path. `init`,
`rig add` and `upgrade-city` write one entry per directory above each rig and
each worktree base into `<city>/.claude/settings.json`, which gc merges into the
file it passes with `--settings`; other keys in that file stay. The operator's
own terminal is not affected, except a Claude Code opened in the city directory.

`preflight` checks it as `agent-rules`: first the files on disk against the
settings, then Claude Code itself, started with the agents' options in a
temporary directory under the worktree base. A hook records each instruction
file it loads and another refuses the prompt, so no model is called. Its start
message lists plugins and MCP servers; any that is not Claude Code's own fails
the check too. Files, plugins and servers an administrator manages are accepted.

Verified with Claude Code 2.1.355 and gc 1.5.3 by the transcript of a session in
a worktree under the home directory: before, `~/.claude/CLAUDE.md` was listed;
after, only the rig's `CLAUDE.md`, `AGENTS.md` and `.claude/rules`.

### Tools no role uses

The same file turns off tools of Claude Code that no role uses: `Artifact`
(`enableArtifact`), which publishes to the operator's claude.ai account; the
built-in chart plugin (`cc-plugin-easel@builtin`); and `AskUserQuestion`,
`ReportFindings`, `ScheduleWakeup`, `Workflow` and the tools that act on the
operator's Claude account or devices (`PushNotification`, `RemoteTrigger`,
`SavePlugin`, `SendToProject`, `SendToProjectContext`; all `permissions.deny`), which
need a person or a feature the pipeline does not use. In an interactive session
of 2.1.355 with the agents' options and Opus 5.6, `/context` estimated 32.6k
tokens before the first prompt with them and 13.8k without; the definitions of
all tools went from 24.6k to 6.2k. To keep one, set `enableArtifact` or the plugin
to `true` there, or list the tool in `permissions.allow`.

### Folder trust

Claude Code asks once per repository whether its folder is trusted, and an agent
that meets the question exits. The answer is the operator's consent, so Bullet
Farm never records it: `init` and `rig add` say when it is missing, and
`preflight` fails `claude-trust` with the one step to take. Claude Code keeps it
per main checkout in `~/.claude.json`; worktrees follow, a parent folder's trust
does not cover a repository inside it. gc 1.5.3 tries to answer the question
itself, but does not recognise the wording of 2.1.355.

**Adopting it in an existing city.** `preflight` fails the `tiers` check until
`<city>/providers.toml` has the two lines above. For browser scenarios copy the
`browser` option from `city/providers.toml` too. `upgrade-city` writes the agent
settings; until then `agent-rules` fails when a file from outside is loaded.

## Claude tier mapping

| Tier | Claude model | Roles |
|---|---|---|
| `strong` | Opus 5.6, `claude-opus-5-6` | Architect, Design Reviewer |
| `standard` | Opus 5.6, `claude-opus-5-6` | Hands (Backend, Frontend, Fullstack, Security and the legacy `implementer` pool), Solo, Tester, QA planner, Manual QA, `reviewer`, `reviewer-security`, `reviewer-strong`, `reviewer-security-strong`, Code Review final reviewer (`review-final`) |
| `cheap` | Sonnet 5.6, `claude-sonnet-5-6` | Integrator, setup Scout, Code Review triage, `reviewer-cheap`, `reviewer-security-cheap`, the suspended `unit-root` parking pool, gc's title generation |

Rationale:

- **Opus plans and reviews designs** (owner decision, 2026-12-22; Fable did
  before). `strong` and `standard` now start the same model with the same
  effort. The tier stays, because the design and its review decide what every
  later step does: they can move to another model or effort in one line.
- **Opus implements.** The Hands used to run on the cheap tier. A failed
  unit gate re-engages the same tier, and each retry re-reads the design, the
  rules and the gate output, so an implementer that passes its gate the first
  time can cost less than a cheaper one that needs several attempts. There is
  no automatic escalation, so the tier has to be right from the start.
- **Sonnet assists.** Integration, triage, profile discovery and cheap review
  lanes are assembly and summary over structured inputs. Sonnet does them
  well, and it is the smallest model the pack uses.
- **Haiku is not used.** Every cheap-tier role still reads and judges
  (a review lane, a triage verdict, a merge), and Sonnet is the smallest model
  the pack relies on for that. `tests/lib/tiers_test.sh` checks that no Claude
  tier, and therefore no role, resolves to a Haiku model.

### Adopting the mapping in an existing city

A city keeps the `providers.toml` it was created with; changing the template
changes only new cities. `preflight` (`tier-defaults`) and `upgrade-city --check`
name each tier that differs, and whether it is an earlier default or the
operator's own choice. To move an existing city to this mapping, either:

- run `bulletfarm --city <city> upgrade-city --apply-tiers`. It changes only
  tiers that still have a default an earlier version shipped
  (`BF_FORMER_TIERS` in `lib/tiers.sh`; a change of the template's defaults adds
  the old ones there) and leaves the operator's own choices;

- edit the three Claude `flag_args` lines in `<city>/providers.toml`:

  ```toml
  { value = "strong", label = "Strong", flag_args = ["--model", "claude-opus-5-6"] },
  { value = "standard", label = "Standard", flag_args = ["--model", "claude-opus-5-6"] },
  { value = "cheap", label = "Cheap", flag_args = ["--model", "claude-sonnet-5-6"] },
  ```

- or render a scratch city into a new directory and copy its file over,
  keeping a backup of the old one (`<rig-path>` is any existing directory;
  `--render-only` writes nothing to it):

  ```sh
  city/create.sh --render-only --city /tmp/bf-render --rig-name demo --rig-path <rig-path>
  cp -f <city>/providers.toml <city>/providers.toml.bak
  cp -f /tmp/bf-render/providers.toml <city>/providers.toml
  ```

  Copying replaces any local changes to the file, such as a Codex mapping of
  your own; compare with `diff` first.

Then run `gc --city <city> bulletfarm preflight`. The Hands' new tier comes
from the pack's `agent.toml` files, so a city that imports the updated pack
picks it up without edits, unless its `city.toml` patches a Hand pool's
model. Sessions already running keep the model they started with; new pool
sessions start on the new mapping. Unit beads created before the change keep
their recorded `bf.tier` for attribution.

## Fixed role assignments

The default Architect uses `strong`. Hands, Solo and Tester use `standard`.
Integrator, Scout and Code Review triage use `cheap`. Code Review triage assigns
non-security lanes to the fixed `reviewer-cheap`, `reviewer` or
`reviewer-strong` pool before a review starts. Security uses the corresponding
`reviewer-security-cheap`, `reviewer-security` or `reviewer-security-strong`
pool. The cheap pools use `cheap`; the others use `standard`: the owner
decided Opus is enough for review lanes, so the `-strong` pools differ from
the standard ones only by name. The final reviewer uses `standard` too: the
owner moved it to Opus after a dogfood review, so all of Code Review runs on
Opus at most.

For a rig-wide role override, add a patch to the city's `city.toml`. For
example, this moves newly started Backend sessions in the `example` rig back
to the cheap tier:

```toml
[[patches.agent]]
dir = "example"
name = "bulletfarm.backend"
option_defaults = { model = "cheap" }
```

The role's tier resolves through the active harness in `providers.toml`.
A pool session starts before it claims work. Its model therefore stays
fixed while it processes a unit, including attempts after a failed gate.
The Architect controls the number of Hands through the work plan;
operators configure the role's tier at the city level.

## What the pack has to absorb: Claude Code vs Codex

| Concern | Claude Code (`claude`) | Codex CLI (`codex`) | What the pack does |
|---|---|---|---|
| Unattended permissions | `permission_mode = "unrestricted"` → `--dangerously-skip-permissions` | `unrestricted` → `--dangerously-bypass-approvals-and-sandbox` | Both set to `unrestricted`; the run's worktree is the isolation boundary. |
| Sandboxed mode | `auto-edit` → `--permission-mode acceptEdits` (still prompts for shell) | `auto-edit` → `--sandbox workspace-write --ask-for-approval never` | Not used. Assumed (not tested): Codex's `workspace-write` sandbox blocks network by default, and agents reach each bead store's Dolt server over TCP, so a sandboxed Codex agent could not close its own bead. |
| Default model | none; we set the tier | built-in default `gpt-5.5` is **refused for ChatGPT-account logins** ("not supported when using Codex with a ChatGPT account", verified) | The tier default replaces it. |
| Model flag | `--model <id>` | `--model <id>` | Rendered from the tier. |
| Reasoning effort | `--effort <level>`; gc default `max`; `CLAUDE_CODE_EFFORT_LEVEL` beats the flag | `-c model_reasoning_effort=<level>`; gc default `xhigh` | Set per tier in the tier's `flag_args`, overridable per role; gc's default dropped and the Claude variable pinned empty. See "Reasoning effort". |
| Project instructions file | `CLAUDE.md` | `AGENTS.md` | Not yet handled: the rig's rules must reach both (see AGENTS.md, "Reads every harness's rules"). |
| Fresh session id | `--session-id <uuid>`: gc chooses the id up front | no such flag: the id is only known after start | Transcript lookup for Codex has to find the session after the fact. |
| Resume | `--resume <id>` (flag), `--fork-session` | `codex resume <id>` (subcommand), no fork | Agents use `wake_mode = "fresh"`, so resume is not relied on. |
| Session files | `~/.claude/projects/<cwd-slug>/<session-id>.jsonl` | `~/.codex/sessions/YYYY/MM/DD/rollout-<time>-<id>.jsonl`; first line is `session_meta` with `cwd` | Token attribution must read both formats. |
| Token usage | per-message `usage` in the transcript | per-response `token_usage_record`; older rollouts expose per-turn `last_token_usage` in `token_count` | The collector reads both Codex forms and Claude responses. Codex cumulative totals are never added. See `docs/guzzoline.md`. |
| Readiness | prompt prefix `❯`, gc waits 10 s | prompt prefix `›`, 3 s | gc's built-ins. |
| Hooks | gc passes `--settings <city>/.gc/settings.json` | Codex hooks file; gc has a `codex-hooks-drift` doctor check | gc's built-ins. |
| ACP transport | supported | not supported | Default tmux transport for both. |
| Login | `claude` login or `ANTHROPIC_*` env | `codex login` (ChatGPT) or `OPENAI_*` env | Preflight checks the active CLI is on PATH. For Claude Code it also checks the exit status of `claude auth status` without starting a model session. |

## City pack and routing

`city/create.sh` renders the city's own `pack.toml` from
`city/pack.toml.in`. Its `[imports.bulletfarm]` section points to the
installed pack, by the path upgrades keep (`bf_pack_installed` in
`lib/common.sh`), or to the checkout setup ran from. The binding name `bulletfarm` determines both the operator command
namespace (`gc bulletfarm <verb>`) and each rig agent's qualified name
(`<rig>/bulletfarm.<role>`). Formula steps address these names through
`metadata.gc.run_target`. Keep the binding name when changing the source
path so those commands and routes keep working.

During setup, `gc doctor --fix --check builtin-pack-imports` adds gc's
bundled core and bd imports. It can rewrite the city pack's formatting and
comments. Keep these explanations here so they also survive later repairs.

## Observed side effects to deal with later

- A rig agent's default working directory is the rig root, and on first launch
  gc writes `.claude/`, `.agents/` and `.gc/` there, and `gc rig add` edits the
  rig's `.gitignore`. The rule "the rig's own checkout is never modified"
  needs agents to work in run worktrees (`work_dir`) before the first real
  run.
- `gc rig add` also creates the rig's bead store in `<rig>/.beads`, and its
  `bd init` commits it unless git ignores it. How setup keeps that out of the
  rig's tracked files is in [rig-store.md](rig-store.md).
