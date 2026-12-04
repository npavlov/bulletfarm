# Agent Instructions — Bullet Farm

Bullet Farm is a production line for software: a spec goes in, a reviewed
merge request comes out. It is a **Gas City (`gc`) pack** plus a **control
center** (Go binary with an embedded web UI). The repository is public.

These rules are decisions the owner has made. Follow them; if one seems wrong
for the task in hand, say so and ask — do not work around it.

## What we are building

Version 1 is three things:

1. **The pipeline** — spec → architect plan → implementers → draft PR/MR.
2. **Witness** — automatic code review of new PRs/MRs.
3. **The control center** — progress, control, token analytics, MCP.

Plus on-demand AI QA of one finished feature, and running a feature's local
build in an isolated environment from the panel.

Not in version 1, do not build: interactive development or chat with an agent;
Jira, Slack, Confluence; bug triage; epic readiness; mutation testing;
automatic (unrequested) QA; multi-user management.

## Ground rules

- **Written from scratch.** The owner's earlier private project may be read for
  ideas and pitfalls. Never copy its code, prompts, configuration or history
  into this repository.
- **Nothing company-specific.** No employer, customer, internal host, team or
  person names anywhere: code, comments, fixtures, examples, commit messages.
  Examples use invented, generic projects.
- **Everything in the repository is in English.**
- **Stack-agnostic.** Bullet Farm knows nothing about the language or framework
  of the project it works on. Build, test, lint, start and stop commands come
  from the rig's project profile, discovered at setup and editable by a person.
  Never hardcode a stack's command or path.
- **Reads every harness's rules.** A rig's instructions are collected from
  `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.codex/`, `.cursor/rules`,
  `GEMINI.md`, `.github/copilot-instructions.md` and the like, and given to
  every agent whichever harness runs it.
- **Two execution harnesses in version 1:** Claude Code and Codex.

## Architecture decisions

- **Engine: `gc`.** Orchestration is formulas, orders and check gates in the
  pack. We do not write our own orchestrator.
- **Control center: one native Go binary** with the web UI embedded and
  **SQLite** inside (no cgo, no separate database server, no container
  required). It runs on the host next to `gc`, because it needs tmux,
  worktrees and the harness logins.
- **SQLite holds derived data only** — run history, token usage, review
  history, paired devices. Live state belongs to `gc` and beads and is read
  from them, never duplicated as a second authority.
- **One worktree per run.** All work on a rig happens in worktrees; the rig's
  own checkout is never modified by a run.

## Models and agents

- **Agents name a tier, never a model.** Tiers map to concrete models per
  provider in one configuration file.
- **Strong plans, cheap implements.** The architect (Imperator) runs on the
  strong tier. It decides how many cheap-tier implementers the spec needs and
  engages only those — or decides that a single model implements the whole spec.
- **No automatic escalation.** A failed gate re-engages the same agent on the
  same tier. Nothing moves to a stronger model on its own.
- **Every token is attributed** to run → unit → role → model, for both
  harnesses.

## Pipeline

- **The plan is written into the spec file itself**, as a section of that same
  file. There is no separate plan artifact.
- **Two modes per run.** Manual: stop after the plan and wait for a person to
  read, edit and approve. Automatic: plan and continue.
- **Gates run the project profile's commands.**

## Witness (code review)

- Review is switched on per **forge + repository** as an **order** with
  filters (authors, labels, target branch, paths, drafts). Orders can be
  created, edited, enabled, disabled and removed.
- GitHub and GitLab sit behind one forge interface.
- Reviewers only record findings. **The gate is the only thing that writes to
  the forge.**
- An order can run report-only (nothing posted).

## Control center, network and MCP

- **Feature parity.** Every operator action exists in the CLI, the panel and
  MCP. A feature is not done until all three have it. The one exception is the
  terminal.
- **The terminal is local only.** The only hands-on surface is a plain tmux
  window in a run's worktree. It is never served to another device and has no
  MCP tool.
- **Network access.** From the same machine: no authentication. From any other
  device: a device token, obtained by pairing — the panel or CLI shows a QR
  code and a link carrying a short-lived one-time code. Paired devices can be
  listed and revoked.
- **One administrator.** Keep an identity seam so users can be added later;
  build no user management now.

## Control center UI: the design system

The full contract is `control-center/web/src/design-system/README.md`. In short:

- **Every visible element comes from the design system.** Screens do not write
  their own buttons, inputs, tables, dialogs or status labels.
- **Reuse first**: an existing component, a variant of one, or a composition.
- **If something is missing, add it to the design system in the same change**
  and use it from there. Never a one-off inside a screen. Prefer a new variant
  to a new component.
- **Tokens only.** No raw colours, sizes or font names outside
  `design-system/tokens.css`.
- **Screens own layout only**, and never restyle a component from outside.
- **Two themes, Night and Day**, switched by one toggle. Components contain no
  theme-specific code; a new colour gets a value in both themes and is checked
  for contrast in both.
- Update the inventory in the design system README whenever a component is
  added or changed.

## Brand

`brand/` is the reference for the logo, palette, type and names. The SVGs are
generated: edit `brand/generate.py` and run it, never edit an SVG by hand.

| Name | Meaning |
|---|---|
| Bullet Farm | The product. |
| Rig | The repository being worked on. |
| Imperator | The architect: the strong model that plans. |
| Hands | The implementers the Imperator engages. |
| Witness | The code review track. |
| Guzzoline | Token spend and budgets. |
| Harvest | A finished run. |

Use these names in the product. In code, a plain word is fine where it is
clearer (`architect`, `review`).

## Working in this repository

- **Tasks live in `bd`.** No markdown TODO lists, no other tracker. When the
  owner makes a decision, record it on the affected task.
- **Commit and push to `origin` (github.com/npavlov/bulletfarm) as work is
  finished.** The owner has asked for everything to be published there. Never
  force-push, and never push anything that breaks the "nothing
  company-specific" rule.
- **Use non-interactive flags** for file operations (`cp -f`, `mv -f`,
  `rm -f`): an aliased `-i` prompt hangs an agent forever.
- **Decisions here are the owner's.** When a new one is made, add it to this
  file in the same change.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:1105d646 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Do not run git commits, git pushes, or Dolt remote sync unless explicitly asked. At handoff, report changed files, validation, and suggested next commands.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same conservative git policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Handle git/sync by active profile**:
   ```bash
   # Conservative/minimal/default: report status and proposed commands; wait for approval.
   git status

   # Team-maintainer opt-in only, unless current instructions forbid it:
   git pull --rebase
   git push
   git status
   ```
5. **Hand off** - Summarize changes, validation, issue status, and any blocked sync/commit/push step

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Do not commit or push without clear authority from the active profile or the current user request.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->

<!-- BEGIN BEADS CODEX SETUP: generated by bd setup codex -->
## Beads Issue Tracker

Use Beads (`bd`) for durable task tracking in repositories that include it. Use the `beads` skill at `.agents/skills/beads/SKILL.md` (project install) or `~/.agents/skills/beads/SKILL.md` (global install) for Beads workflow guidance, then use the `bd` CLI for issue operations.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale. Codex 0.129.0+ can load Beads context automatically through native hooks; use `/hooks` to inspect or toggle them.
- Keep persistent project memory in Beads via `bd remember`; do not create ad hoc memory files.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.
<!-- END BEADS CODEX SETUP -->
