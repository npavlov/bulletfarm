# Providers, harnesses and model tiers

Status: accepted. Verified against gc 1.5.1, bd 1.3.4, Claude Code 2.1.336 and
Codex CLI 0.169.0. Claude tier mapping revised 2026-12-09 (bf-gjb), model ids
checked with Claude Code 2.1.340.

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
6. **Claude tiers: Fable plans and reviews, Opus implements, Sonnet assists.
   Haiku is not used.** The template maps `strong` to Fable 5.2
   (`claude-fable-5-2`), `standard` to Opus 5.5 (`claude-opus-5-5`) and
   `cheap` to Sonnet 5.5 (`claude-sonnet-5-5`). The Codex mapping is
   unchanged. See "Claude tier mapping" below.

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
choices = [ { value = "strong", flag_args = ["--model", "claude-fable-5-2"] }, ... ]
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
`claude -p --model <id>` for `claude-fable-5-2`, `claude-opus-5-5`,
`claude-sonnet-5-5` (current mapping); `codex exec --model <id>` for
`gpt-5.6-sol`, `gpt-5.6-terra`, `gpt-5.6-luna`.

## Claude tier mapping

| Tier | Claude model | Roles |
|---|---|---|
| `strong` | Fable 5.2, `claude-fable-5-2` | Architect, Design Reviewer, Code Review final reviewer, `reviewer-strong`, `reviewer-security-strong` |
| `standard` | Opus 5.5, `claude-opus-5-5` | Hands (Backend, Frontend, Fullstack, Security and the legacy `implementer` pool), Solo, Tester, QA planner, Manual QA, `reviewer`, `reviewer-security` |
| `cheap` | Sonnet 5.5, `claude-sonnet-5-5` | Integrator, setup Scout, Code Review triage, `reviewer-cheap`, `reviewer-security-cheap`, the suspended `unit-root` parking pool, gc's title generation |

Rationale:

- **Fable plans and reviews.** The design and the final review decide what
  every later step does; a mistake there is paid for by every Hand and every
  reviewer. That is where the strongest model is worth its price.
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
changes only new cities. To move an existing city to this mapping, either:

- edit the three Claude `flag_args` lines in `<city>/providers.toml`:

  ```toml
  { value = "strong", label = "Strong", flag_args = ["--model", "claude-fable-5-2"] },
  { value = "standard", label = "Standard", flag_args = ["--model", "claude-opus-5-5"] },
  { value = "cheap", label = "Cheap", flag_args = ["--model", "claude-sonnet-5-5"] },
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
pool. These pools use `cheap`, `standard` and `strong` respectively.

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
| Reasoning effort | `--effort <tier>`; gc default `max` | `-c model_reasoning_effort=<tier>`; gc default `xhigh` | Left at gc's defaults; not tied to the model tier. |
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
`city/pack.toml.in`. Its `[imports.bulletfarm]` section points to the pack
checkout. The binding name `bulletfarm` determines both the operator command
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
