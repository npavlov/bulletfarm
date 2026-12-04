# Contributing to Bullet Farm

Thanks for helping. Read `AGENTS.md` before your first change: it holds the
project's decisions, and changes that contradict them will be sent back.

## Before you open a pull request

- **Run the checks** for what you touched. The pack: `tests/run.sh` and
  `bash -n` on edited scripts. The control center: `make test` in
  `control-center/`. The web app: `pnpm test` and `pnpm build` in
  `control-center/web/`.
- **UI comes from the design system.** Screens use components from
  `control-center/web/src/design-system/` and tokens only. If you need an element
  that does not exist, add it to the design system in the same pull request.
- **Nothing company-specific.** No employer, customer, internal host, team or
  person names in code, comments, fixtures, examples or commit messages. Use
  invented, generic examples.
- **Stack-agnostic.** Do not hardcode a language's or framework's commands or
  paths; they come from the rig's project profile.
- **Every operator action exists in the CLI, the panel and MCP.** A new action
  is not done until all three have it. The terminal is the one exception: it is
  local only.
- **Shell scripts run on bash 3.2.** See `AGENTS.md` for the constructs to
  avoid.

## Tasks

Work is tracked with [beads](https://github.com/gastownhall/beads) (`bd`).
Small fixes can go straight to a pull request; for anything larger, open an
issue first so we can agree on the approach.

## Conduct

This project follows the
[Contributor Covenant 2.1](https://www.contributor-covenant.org/version/2/1/code_of_conduct/).
Be kind, be specific, assume good intent.
