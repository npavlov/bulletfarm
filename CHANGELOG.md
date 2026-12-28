# Changelog

What changes for operators, newest version first. The version is the one
`bulletfarm --version` prints. How a release is made: `docs/release.md`.

## Unreleased

- **A project that tracks its own `.beads/` in git can be a rig.** Give setup a
  separate clone: the project's files stay in git and out of the checkouts, runs
  start from its main branch, and their PRs go there with nothing of Bullet
  Farm's own. Needs git 2.36. `preflight` says when a rig bound on a branch of
  its own has to be prepared before it moves to the main branch.
- **A small change to a published full run can go to one agent.** `rework --light`
  and `review-fixes --light` have Solo make it on the run branch, with no Architect,
  design review or units; the checks and the publication gate run as always and the
  same draft is updated. The panel's rework dialogs and MCP offer the same choice
  and say when a full round is needed. Without it rework works as before.
- `review-fixes`, the run's Draft & feedback tab and MCP offer the verified findings
  of a Code Review of the published revision, posted or only recorded, next to the
  comments. The agent gets each one in full, with an optional note of yours.
- A rework can change an acceptance criterion (`--criterion TEXT --becomes TEXT`).
  The original stays readable, and the agents, the Tester and the final gate use
  the new text.
- Starting or previewing a review says whether its findings will be posted on the
  change or only recorded.
- **Agents run on Opus 5.6, the cheap tier on Sonnet 5.6.** An existing city
  keeps its `providers.toml`: change the models there, see
  `docs/decisions/providers.md`.
- `profile show`, the panel's Project tab and MCP show what the setup scout says
  about its proposal: tests that already fail or skip themselves, and why it is
  blocked.
- A check that starts with `id=$(docker build …)` is no longer said to need a
  program called `build`.
- **Change the spec while you answer a run's questions**: `answer --spec
  PATH=FILE`, the answer dialog and MCP commit the new text on the run branch, and
  the code, the tests and the final gate use it. The Tester stops and quotes both
  when an answer still contradicts a criterion.
- **Correct an answer after the run went on**: `bulletfarm correct`, **Correct…**
  in the panel and the `correct_run` MCP tool change an answer, add a fact or
  change the spec until the design is accepted. No review is spent on a design
  that does not follow the correction. Run `upgrade-city` for each existing city.
- `resume` continues a full run whose unit was blocked or failed: the design and
  the passed units stay. A unit now starts from the verified code of the units
  it needs. Applies to runs whose units start after the upgrade.
- `resume` also continues a run left in Replanning because the Architect's next
  revision was never queued.
- Resuming a direct run whose Solo gate stopped, for example on a missing
  program, runs that gate on the committed work before Solo works again.
- A run whose gate stopped after it pushed is recognised as published: `resume`
  closes it, `abort` finishes it instead of marking it aborted, and `rework` and
  `update` no longer refuse it because origin is ahead.
  keeps its models: `preflight` names the tiers that differ, and
  `upgrade-city --apply-tiers` moves those you did not choose yourself.
- **Agents no longer load your `~/.claude/CLAUDE.md`** or tools no role uses,
  which took up to 19,000 tokens of every request. Run `upgrade-city` for each existing city.
- `init` and `preflight` say when Claude Code does not trust the repository yet.
- Setup keeps the rig's bead store apart from a Beads database the project
  shares through its Git origin. `preflight` reports a rig store that has a Dolt
  remote and how to remove it; cities created with 0.1.0 have one.
- `init`, `rig add` and `preflight` refuse a rig named like its city, for which
  Gas City starts no agent. `init` accepts `--city-name`.
- Gates find the project's tools wherever your shell does, and `profile verify`
  runs the commands in the environment of a gate. A missing program stops the
  step for you instead of using an attempt. For an existing city run
  `bulletfarm upgrade-city` from a shell that finds the tools.
- A returned design review no longer runs a second time when its check times out
  on a busy machine, and a repeated design review starts from what changed.
- Drafts and review comments no longer show paths of your machine: the home,
  the city, checkouts, worktrees and temporary directories become placeholders.
- A finished run says when its target branch has moved: how many commits, which
  files both change, and that its verification belongs to the older base. The
  panel, `show`, `update --check` and MCP `get_run_update` point to `update`.
- Code Review posts at most 5 inline comments by default (was 20), the most
  severe first, and lists the other findings in the summary, one line each. The
  panel, `show` and MCP have all of them in full. An order that names its own
  `max_inline_comments` keeps it.
- Reviewing a change again after new commits checks the earlier findings and
  reviews what changed since, instead of everything. The whole change is still
  reviewed after a rebase that changes its diff, when the target branch changed
  the same files, and with `review --force --full`.
- Code Review no longer posts a finding again that is still open: its thread
  continues, and the summary counts it. One whose thread a person resolved is not
  raised again. The panel, `show` and MCP say which findings are new, still open
  or fixed. Rework from a review's summary gets the listed findings in full.
- A finished run shows where its time went, per step: agent work, gates, waiting
  for Gas City and waiting for a person. Guzzoline offers the published model
  prices for you to confirm, and new tokens are shown apart from cache reads.
- Cleanup removes a worktree whose only leftovers are git-ignored files the
  project profile's commands produced. Any other ignored file still keeps it
  and is named.
- Aborting a rework or an update returns the run to its published revision and
  keeps the unfinished work on a local branch. For a run already aborted that
  way, run `bulletfarm abort RUN` once more.
- The runs list fits its page at 1024 px: no column overlaps the next, long text
  wraps, and it says who works on what, such as "Security is writing
  checkout-recovery", also for the units of the full flow. So do `status`,
  `show` and MCP.
- Every run has an **Agents** tab: who works on it now, on which step, with
  which model, and who worked before, with time and result. The same list is
  `bulletfarm agents list --run RUN` and the MCP tool `list_run_agents`.
- Watch a running agent's console in the browser, read-only, from the run's
  Agents tab or the session's page. Local panel only; it sends nothing to the
  agent and neither resizes nor keeps awake its session.
- **A city at rest takes much less of the machine.** The panel reads runs every
  few seconds only while one is at work, `show` and `status` read the store once,
  and new cities skip gc orders they have no use for; run `bulletfarm
  upgrade-city` for an existing one.
- `retry-gate`, also from the panel and MCP, runs the gate as Gas City does, not
  in your shell, so it no longer passes or fails for a reason only your shell has.
- `profile verify`, `profile approve`, `preflight`, the panel and MCP warn when a
  profile command names a path of your machine, which the committed file publishes.
- A setup that fails or is interrupted leaves no store server of the new city running.
- A gate no longer repeats build, lint, typecheck and test on files an earlier
  gate of the run saw pass; the run and the draft say so. Final checks still run
  every time, unless the profile sets `reuse = true` for one.
- A gate that runs out of time stops the step for you instead of using an
  attempt; `resume` continues it. The checks that had 5 minutes now have 15.

## 0.1.0 - 2026-12-17

The first release. Bullet Farm takes a written feature specification and
produces a draft pull or merge request whose checks passed, using coding
agents that run on your own machine under [Gas City](https://github.com/gastownhall/gascity).

### What it does

- **Pipeline.** Dispatch a spec folder committed to your repository. In the
  **full** flow an Architect writes `design.md`, an independent Design Reviewer
  checks it, specialists (Backend, Frontend, Fullstack, Security) implement its
  units in separate worktrees, and an Integrator merges them. In the **direct**
  flow one agent implements a small spec, followed by a Tester unless you
  switch it off. You choose whether a reviewed design waits for your approval
  (`manual`, the default) or proceeds (`automatic`).
- **Clarifying questions.** Before the design or the code, the agent may ask up
  to five questions, each with the default it would otherwise take. The run
  waits, without a live session, until you answer.
- **Your project's own checks decide.** Build, test and lint commands come from
  a project profile that setup drafts and you approve. Optional final checks
  cover integration or contract tests and their prerequisites. Only a gate
  pushes and opens the draft, after every required check passed. An optional
  `install` command puts the dependencies in place once before the checks.
- **CI results.** A finished run shows how your project's CI judged the published
  draft, so a failing check does not look finished. You can send the failing
  checks, with the end of their logs, back to the pipeline.
- **Code Review.** Review one pull or merge request on demand, or watch a
  repository with an automation. Specialist reviewers record findings and a
  final reviewer verifies them. A new automation starts disabled and
  report-only: nothing is posted until you choose to publish.
- **AI Manual QA.** On request, or when a draft becomes ready for review, an
  agent plans scenarios from the spec's criteria and runs them in an isolated
  local build through HTTP or a browser.
- **Control center.** One program with the web UI inside, on
  `127.0.0.1:7788`: runs, designs, changed files, agents, automations, a
  terminal in the run's worktree, storage health and settings. Other devices
  need a token obtained by pairing.
- **Guzzoline.** Tokens and estimated cost by run, unit, role and model, with
  budgets and model prices you can edit.
- **Upgrades keep cities working.** A city follows the installed version;
  `bulletfarm upgrade-city` moves an older one, checks it and refuses while a
  run is in flight. An idle city spends no tokens.
- **Agents get nothing of yours.** They start without your own Claude Code
  settings, hooks, plugins, skills, memory, MCP servers and account connectors
  (mail, calendar, notes): only with the project's rules and the tools of their
  role. A login or proxy kept in your own settings goes into the city's
  `providers.toml`; `preflight` says when that may be needed.
- **The same actions everywhere.** The `bulletfarm` command, the panel and an
  MCP server offer the same operator actions; the terminal is local only.

### Requirements

- macOS or Linux, on arm64 or amd64.
- Gas City (`gc`) 1.5.1 or newer and Beads (`bd`) 1.3.4 or newer, with Dolt
  and an author identity set in it (`dolt config --global`).
- Git, tmux, jq, Ruby 2.6 or newer and Bash 3.2 or newer.
- Claude Code, logged in. Runs use your own subscription or API account and
  spend its tokens.
- `gh` or `glab`, logged in for your repository's forge.
- For browser scenarios in AI Manual QA: Node.js 20 or newer and Google Chrome.
  Without them those scenarios are reported as untested.

`bulletfarm doctor` checks the tools and logins on a machine.

### Known limits

- **Codex is not verified end to end.** It can be selected when a city is
  created, but Claude Code is the supported harness in this release.
- **GitLab is checked against recorded and hand-written responses only**, not
  against a live GitLab.
- **The macOS programs are not signed with an Apple certificate or notarized.**
  An archive downloaded with a browser is quarantined; `docs/install.md` says
  what to do.
- **A city keeps the build it was created with.** Installing a newer version
  does not move existing cities; `docs/install.md` has the step that does.
- **One administrator.** There are no user accounts. The built-in listener
  speaks plain HTTP: use LAN access only on a network you trust.
- **Agents run with the harness's permission prompts switched off**, as your
  user, so your files and logins are within their reach. Use Bullet Farm on
  repositories and specs you trust.
- **Not included:** chat with an agent, Jira, Slack or Confluence, bug triage,
  deployment. The pipeline ends at the draft.
