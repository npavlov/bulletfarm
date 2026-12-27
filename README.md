<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/lockup-on-dark.svg">
    <img src="brand/lockup-on-light.svg" width="432" alt="Bullet Farm">
  </picture>
</p>

# Bullet Farm

**Multi-agent software production line: a spec goes in, a reviewed pull request comes out.**

[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Go version](https://img.shields.io/github/go-mod/go-version/npavlov/bulletfarm?filename=control-center%2Fgo.mod)](control-center/go.mod)
[![Gas City 1.5.1 or newer](https://img.shields.io/badge/gc-%E2%89%A51.5.1-blue)](pack.toml)

Bullet Farm is for maintainers who already use coding agents and want to hand off a feature with explicit acceptance criteria. A single agent can drift on a large spec. Splitting it across several agents leaves the maintainer to coordinate edits, review the result and account for model spend.

The project packages that work as a [Gas City](https://github.com/gastownhall/gascity) workflow with a local control center. A strong model plans the work, cheaper models implement bounded units, and the repository's own commands decide what passes. Interactive agent chat and ticket triage are outside the scope of version 1.

## What works today

| Area | Implemented workflow |
|---|---|
| Pipeline | Full and direct dispatch from a committed spec, independent design review, optional operator approval, specialist worktrees and gates, acceptance testing, integration and draft PR/MR publication. |
| Code Review | Per-repository GitHub/GitLab watches, eligibility filters, specialist and security review, verified findings, report-only or gated publication, and review history. |
| Control center | Runs, plans, changes, agents, automations, AI Manual QA, paired-device access and equivalent CLI, HTTP and MCP operator actions. |
| Guzzoline | Historical token attribution by run, unit, role and model, formula attempts, model prices, estimated cost and budgets. Live state remains in Gas City and Beads. |
| Health | SQLite and artifact growth, dependency status, confirmed backups, derived-history reset and stale-worktree cleanup. |

The repository's synthetic and offline-fixture suites cover these workflows, and the pipeline and Code Review have run with live models on a Go and a TypeScript project on GitHub, AI Manual QA on the TypeScript one. Live GitLab verification remains deferred; [CHANGELOG.md](CHANGELOG.md) lists the known limits.

## How a feature moves through the pipeline

A **rig** is the repository being worked on. In the full flow the Architect reads the spec folder, the rig's rules and its project profile. It writes the design and work plan to `design.md` in the spec folder. An independent Design Reviewer checks that exact revision before implementation. Each Hand, including Security for protection-sensitive units, gets a unit, a branch and its own worktree. Build, test and lint commands come from the rig's profile.

```mermaid
flowchart TD
    spec[Spec folder] --> architect[Architect] --> design[design.md] --> review[Independent design review]
    review -->|Manual pass| approve[Operator approval]
    review -->|Automatic pass| hands[Design-selected specialists]
    review -->|Material findings| architect
    approve --> hands
    hands --> gates[Unit gates] --> tester[Tester where selected] --> integrate[Integrator merges into run branch]
    integrate --> final[Integrate gate runs full checks] --> draft[Draft PR or MR]
    draft -. Matching review order .-> witness[Code Review]
    panel[Control center] -. Tracks progress and Guzzoline .-> gates
```

The operator can also choose the direct flow for a small spec. Solo implements the whole feature on the standard tier, and the Tester checks it against the spec. In either flow the Tester can be switched off per run. The integrate gate owns the push and draft creation.

## Install

Bullet Farm runs on macOS and Linux, on arm64 and amd64.

- **A release archive** needs no build tools. Download the archive for your system from the [releases page](https://github.com/npavlov/bulletfarm/releases), check it against the checksums file, unpack it and run its `tools/install.sh`.
- **From source**, with Go, Node.js, pnpm, make, Git and Ruby:

  ```bash
  git clone --depth 1 https://github.com/npavlov/bulletfarm.git
  ./bulletfarm/tools/install.sh
  ```

- **Homebrew**:

  ```bash
  brew tap npavlov/bulletfarm https://github.com/npavlov/bulletfarm.git
  brew install npavlov/bulletfarm/bulletfarm
  ```

The first two install into `~/.local`; add `~/.local/bin` to your `PATH`. The [install guide](docs/install.md) has the exact commands, checksum verification, upgrades and removal. [CHANGELOG.md](CHANGELOG.md) lists what each version does and its known limits.

## Quickstart

You need the [requirements](#requirements) below and a repository on GitHub or GitLab with a spec folder such as `specs/my-feature/`, holding requirements and acceptance criteria, committed and pushed to its default branch.

**1. Check the machine.** Every line should say `ok`; a `FAIL` line says what to run. On a new machine that usually includes Dolt's author identity, which Gas City needs to create its stores.

```bash
bulletfarm doctor
```

**2. Trust the repository in Claude Code.** Claude Code asks once whether you trust a folder, and an agent that meets the question exits. Open your repository's main checkout once, choose "Yes, I trust this folder" and leave with `/exit`. Bullet Farm never answers for you; `init` and `preflight` say when it is missing.

```bash
cd /absolute/path/to/repository && claude
```

**3. Create a city for your repository.** A city is a directory outside the repository that holds Bullet Farm's settings and live state. `init` asks about each setting and offers what it read from the repository, then shows a summary and waits for your yes. `gc start` then starts the agents' supervisor.

```bash
export CITY="$HOME/.local/share/bulletfarm/cities/main" RIG="/absolute/path/to/repository"
bulletfarm init --city "$CITY" --rig-path "$RIG"
gc start "$CITY"
```

**4. Confirm your project's commands.** A setup scout reads the repository and drafts its build, test and lint commands; this is the first step that spends tokens. Repeat `profile show` until it shows the scout's proposal, correct it with `profile edit` if needed, then verify and approve it. Runs read the profile from the repository, so commit and push it, together with the entries setup added to `.gitignore`.

```bash
bulletfarm --city "$CITY" profile show
bulletfarm --city "$CITY" profile verify
bulletfarm --city "$CITY" profile approve
git -C "$RIG" add .bulletfarm/profile.toml .gitignore && git -C "$RIG" commit -m "Add the Bullet Farm project profile" && git -C "$RIG" push
```

**5. Dispatch the spec.** The run waits for you to approve the reviewed design; add `--mode automatic` to continue without that stop, or `--flow direct` to skip the design for a small spec.

```bash
bulletfarm --city "$CITY" preflight
bulletfarm --city "$CITY" dispatch specs/my-feature
```

**6. Open the control center** and visit `http://127.0.0.1:7788`. **Runs** shows the spec, the current step and what it waits for. `bulletfarm-cc service install -city "$CITY"` runs it in the background instead, from every login on.

```bash
bulletfarm-cc -city "$CITY"
```

**7. Watch the repository's pull requests**, if you want Code Review. A new watch is report-only: it records findings and posts nothing.

```bash
bulletfarm --city "$CITY" order create review-my-rig --forge github --repository OWNER/PROJECT
bulletfarm --city "$CITY" order enable review-my-rig
```

Dispatch pins the target branch's current commit on origin, and the run never changes your checkout. Use **Automations** in the control center to manage Code Review and AI Manual QA rules and **Guzzoline** to see what a run cost.

### Preview the control center with sample data

From a checkout of this repository, start the showcase with Node.js 20.19 or later and pnpm 10.30.3. This preview uses sample runs and needs no city or model credentials.

```sh
cd control-center/web
pnpm install --frozen-lockfile
pnpm dev
```

Open the local address printed by Vite and append `/#/showcase/screen` for the run screen or `/#/showcase` for the component catalogue. The run screen below shows a feature waiting for plan approval, the assigned Hands and the run's token budget.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/control-center-night.png">
  <img src="docs/images/control-center-day.png" alt="Example run screen with a harvested run, a plan awaiting approval and a failed gate. The selected plan shows three queued Hands and 21,904 of 400,000 tokens used.">
</picture>

Watch the [33-second synthetic walkthrough](docs/images/demo-synthetic.gif) of a committed spec, independent design review, a checked offline draft publication and the main control center workflows. It uses fixture agents and an offline forge; it is not presented as a live-model dogfood run.

![Synthetic Bullet Farm walkthrough: spec, design review, checked draft publication and control center](docs/images/demo-synthetic.gif)

### Try the pack configuration

From the repository root, render a city against a disposable Git rig and validate it with Gas City. This exercises the configuration without starting agents or database servers.

```sh
demo_dir=$(mktemp -d)
git init -q "$demo_dir/rig"
city/create.sh --render-only --city "$demo_dir/city" --rig-name demo --rig-path "$demo_dir/rig"
gc config show --validate --city "$demo_dir/city"
bin/bulletfarm --help
```

For a persistent city use `bulletfarm init`, as in the quickstart. Setup makes no commit in that repository. gc keeps the rig's bead store in its `.beads/`, so for a project that tracks `.beads/` in git, give setup a separate clone ([decision](docs/decisions/rig-store.md)). The quickstart uses the installed pack so the city does not depend on a disposable checkout.

### Requirements

- **Host:** macOS or Linux with Gas City (`gc`) 1.5.1 or later, Beads (`bd`) 1.3.4 or later, Dolt, tmux, Git, jq, Ruby 2.6 or later and Bash 3.2 or later. `brew install gastownhall/gascity/gascity` brings `gc`, `bd`, Dolt, tmux and jq. Dolt needs an author identity of its own: `dolt config --global --add user.name "Your Name"`, and the same for `user.email`.
- **Forge:** an authenticated `gh` or `glab`. Gates run without your shell's environment, so they need a login stored in a file or a token in the city; see [push credentials](docs/forge.md#push-credentials).
- **Agent harness:** Claude Code, authenticated. Runs spend your own subscription's or API account's tokens. Codex uses the same tier and provider seams and can be selected during city creation; it is not verified end to end yet.
- **Trust:** agents run as your user with the harness's permission prompts switched off, so they can work unattended. They do not get your own Claude Code settings, `~/.claude/CLAUDE.md`, plugins, MCP servers or account connectors. Use Bullet Farm on repositories and specs you trust.

## Documentation

| Topic | Guide |
|---|---|
| Concepts, daily workflow and day-2 operations | [Operator guide](docs/operator-guide.md) |
| Installing, upgrading, what changed | [Install guide](docs/install.md) · [Changelog](CHANGELOG.md) |
| Operator commands and local service installation | [CLI](docs/cli.md) · [Control center service](docs/service.md) |
| Pipeline roles, model tiers and how the crew is dispatched | [Roles and receipts](docs/roles.md) · [Providers](docs/decisions/providers.md) · [Dynamic roster](docs/decisions/dynamic-roster.md) |
| Repository instructions and review configuration | [Rules catalogue](docs/rules-catalogue.md) · [Code Review](docs/witness.md) · [Review orders](docs/orders.md) · [Forge interface](docs/forge.md) |
| Control center interfaces | [HTTP API contract](control-center/api/openapi.yaml) · [Design system](control-center/web/src/design-system/README.md) |
| Project scope and development checks | [Project decisions](AGENTS.md) · [Checks](docs/ci.md) · [Release procedure](docs/release.md) |

## Contributing and license

Read the [contributing guide](CONTRIBUTING.md) for the development workflow and checks. Bullet Farm is distributed under the [MIT License](LICENSE).
