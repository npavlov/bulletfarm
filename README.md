<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/lockup-on-dark.svg">
    <img src="brand/lockup-on-light.svg" width="432" alt="Bullet Farm">
  </picture>
</p>

# Bullet Farm

**Multi-agent software production line: a spec goes in, a reviewed pull request comes out.**

[![Pack checks](https://github.com/npavlov/bulletfarm/actions/workflows/pack.yml/badge.svg)](https://github.com/npavlov/bulletfarm/actions/workflows/pack.yml)
[![Control center checks](https://github.com/npavlov/bulletfarm/actions/workflows/control-center.yml/badge.svg)](https://github.com/npavlov/bulletfarm/actions/workflows/control-center.yml)
[![Identity scan](https://github.com/npavlov/bulletfarm/actions/workflows/identity.yml/badge.svg)](https://github.com/npavlov/bulletfarm/actions/workflows/identity.yml)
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

The repository's synthetic and offline-fixture suites cover these workflows. Live-model dogfooding and the public-release checklist are still in progress; live GitLab verification remains deferred.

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

From a checkout on macOS or Linux, run `tools/install.sh` to build the
pack and control center in `~/.local`. The build uses Go, Node, pnpm, make,
Git and Ruby. Add `~/.local/bin` to your PATH and run `bulletfarm doctor`.

```bash
git clone --depth 1 https://github.com/npavlov/bulletfarm.git && ./bulletfarm/tools/install.sh
```

Homebrew users can install the development version from this repository:

```bash
brew tap npavlov/bulletfarm https://github.com/npavlov/bulletfarm.git
brew install --HEAD npavlov/bulletfarm/bulletfarm
```

## Quickstart

Install the prerequisites below, including authenticated Claude Code and `gh` or `glab`. In the target repository, commit and push a spec folder such as `specs/my-feature/` with requirements and acceptance criteria. Then run these five commands from any directory; replace the rig path and forge repository with your own:

```bash
git clone --depth 1 https://github.com/npavlov/bulletfarm.git && cd bulletfarm && ./tools/install.sh
export CITY="$HOME/.local/share/bulletfarm/cities/main" RIG="/absolute/path/to/rig"
"$HOME/.local/libexec/bulletfarm/current/city/create.sh" --city "$CITY" --rig-name my-rig --rig-path "$RIG" --preflight
gc start "$CITY" && bulletfarm --city "$CITY" dispatch specs/my-feature --mode automatic
bulletfarm --city "$CITY" order create review-my-rig --forge github --repository OWNER/PROJECT && bulletfarm --city "$CITY" order enable review-my-rig
```

The installer prints its bin directory; ensure `$HOME/.local/bin` is on `PATH`. City creation validates the host and discovers the rig's project profile without leaving store servers running. `gc start` starts supervision, and dispatch pins the target branch's current origin commit. Automatic mode runs implementation after independent design review passes; omit `--mode automatic` to approve the reviewed plan manually. The review watch starts in report-only mode by default, so it records findings without posting them.

Open the control center in a separate terminal with `bulletfarm-cc -city "$CITY"`, then visit `http://127.0.0.1:7788`. **Runs** shows the spec, current step and next action. Use **Automations** to manage Code Review and AI Manual QA rules and **Guzzoline** to inspect recorded development cost.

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

For a persistent city, supply a new city directory and the path to the Git repository you want to register, and omit `--render-only`. Setup makes no commit in that repository and refuses one that tracks `.beads/` in git, because gc keeps and rewrites the rig's bead store there ([decision](docs/decisions/rig-store.md)). Start it with `gc start <city-dir>` and check it with `bin/bulletfarm --city <city-dir> preflight`. The quickstart above uses the installed pack so the city does not depend on a disposable checkout.

### Requirements

- **Pack host:** macOS or Linux, Git, Bash 3.2 or later, Gas City (`gc`) 1.5.1 or later, and Beads (`bd`) 1.3.4 or later. Running agent sessions uses tmux. Use an authenticated `gh` or `glab` CLI for your forge.
- **Agent harness:** Claude Code is the first supported harness and must be authenticated before a live run. Codex uses the same tier and provider seams and can be selected during city creation; the live end-to-end verification matrix is still being completed.
- **Control center:** Build the UI with `pnpm build` in `control-center/web/`, then run `make build` in `control-center/` with the [Go version specified in the module](control-center/go.mod). The resulting `bin/bulletfarm-cc` embeds the UI and uses SQLite on the host.

## Documentation

| Topic | Guide |
|---|---|
| Concepts, daily workflow and day-2 operations | [Operator guide](docs/operator-guide.md) |
| Operator commands and local service installation | [CLI](docs/cli.md) · [Control center service](docs/service.md) |
| Pipeline roles, model tiers and how the crew is dispatched | [Roles and receipts](docs/roles.md) · [Providers](docs/decisions/providers.md) · [Dynamic roster](docs/decisions/dynamic-roster.md) |
| Repository instructions and review configuration | [Rules catalogue](docs/rules-catalogue.md) · [Code Review](docs/witness.md) · [Review orders](docs/orders.md) · [Forge interface](docs/forge.md) |
| Control center interfaces | [HTTP API contract](control-center/api/openapi.yaml) · [Design system](control-center/web/src/design-system/README.md) |
| Project scope and development checks | [Project decisions](AGENTS.md) · [Continuous integration](docs/ci.md) |

## Contributing and license

Read the [contributing guide](CONTRIBUTING.md) for the development workflow and checks. Bullet Farm is distributed under the [MIT License](LICENSE).
