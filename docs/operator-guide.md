# Operator guide

Bullet Farm turns a committed feature specification into a reviewed draft pull
or merge request. Gas City orchestrates the work; the control center, CLI and
MCP expose the same operator actions. This guide explains the operating model
and the day-2 actions. The [quickstart](../README.md#quickstart)
sets up a first city and run.

## Concepts

| Concept | Meaning |
|---|---|
| **Rig** | The Git repository Bullet Farm works on. Its own checkout is never modified by a run. The rig profile supplies stack-specific build, test and lint commands. |
| **City** | The Gas City workspace that binds rigs, provider tiers, orders and local settings. It is separate from every rig. |
| **Run** | One Feature, AI Manual QA or Code Review execution. A Feature run has a type, source, pinned target commit, current phase and explicit next action. |
| **Plan** | The Architect's `design.md` in the spec folder: technical design, bounded units, specialist assignments, acceptance criteria, dependencies and budget. It is committed with the implementation. |
| **Hands** | The standard-tier Backend, Frontend, Fullstack or Security specialists implementing full-flow units. Each has its own branch and worktree. Direct flow uses Solo instead. |
| **Order** | A city's scheduled automation. Code Review watches eligible PRs/MRs; an AI Manual QA order watches for an observed draft becoming ready. |
| **Budget** | A Guzzoline spending limit and the historical token/cost measurements used to evaluate it. |
| **Harvest** | A finished run. Its draft and history remain inspectable; publication alone does not authorize worktree cleanup. |

Gas City and Beads own live state. SQLite contains derived history only: run
and review history, token observations, formula attempts, paired devices and
storage measurements. Resetting derived history does not change live agents,
convoys, branches or forge objects.

## Daily operation

### Start and inspect

Start the city with `gc start CITY`, run `bulletfarm --city CITY preflight`, and
start `bulletfarm-cc -city CITY`. The panel opens on **Runs**. A run explains
what it is waiting for, who can advance it and the last confirmed transition.
Use **Refresh** after repairing an external dependency; use the run's explicit
action instead of editing Beads state by hand.

### Dispatch a feature

Choose **Runs → New run → Feature**, or run:

```sh
bulletfarm --city CITY dispatch specs/my-feature --flow full --mode manual
```

The spec must exist on the rig's fetched target branch. Dispatch records that
branch and commit before creating a worktree. **Full** produces a design and
specialist units; **direct** sends the whole spec to Solo. Full flow selects
feature-local Tester work per unit; direct flow includes a Tester by default.

Both full-flow modes require independent review of the exact `design.md`
digest. **Automatic** proceeds when that review passes. **Manual** then waits
for an operator to approve the reviewed plan or send it back. Review material
findings before approving. Sending back creates a revision and requires another
independent review; an optional note can focus that revision.

During implementation, **Progress** shows unit and gate attempts, **Changes**
shows committed and uncommitted files, and **Design** retains the reviewed
revision. The integrate gate—not an agent—pushes the run branch and opens one
draft only after all checks pass.

### Review and QA

A Code Review order can be report-only or can publish verified findings through
its gate. Filters control authors, labels, target branches, paths and drafts.
Security-sensitive changes receive an independent Security Reviewer. Reviewers
record findings; only the publication gate writes to the forge.

AI Manual QA tests a finished feature at its pinned published revision. Start
it from the source run or configure a draft-to-ready QA order. QA derives a
criterion-linked plan, executes browser or HTTP scenarios and records evidence.
A QA run does not silently retest a different head.

### Agents and terminal

**Agents** lists live rig sessions with their role, model and reasoning effort,
run and unit. The model and effort say where they were read: recorded from the
session's responses, or configured at launch (the command gc started it with)
until a response is recorded. Open a session to inspect its assignment or
suspend it. A feature's **Terminal** tab shows its
tmux session in the browser, with launchers for a shell, Claude Code, Codex and
a desktop IDE, and can open the same session in a host terminal window. It is
served only to the panel on the host, never to paired devices or MCP.

## Day-2 operations

| Situation | Operator action |
|---|---|
| A run is waiting for plan approval | Read the prose, structured units and independent review result; approve or send back that exact revision. |
| A gate refused its step's last attempt and waits for you (**Gate decision** in the runs list, Needs you, `bulletfarm status` and the run) | Open the attempt output, repair the cause, then **Retry gate…** or **Skip gate…** on Verification (`bulletfarm retry-gate RUN ITERATION`, `skip-gate … --reason`; `bulletfarm show RUN` prints both). The same role and tier are re-engaged; there is no automatic model escalation. |
| A run waits for **The forge** or **The bead store** | Nothing to do while it lasts: the gate repeats the call it could not make until the time the run names, with no agent at work and no attempt used ([details](profile.md#when-the-forge-or-the-bead-store-does-not-answer)). If the outage lasts longer, the attempt ends and the step is tried again or fails; then **Resume**. |
| An agent returned `blocked`, or a unit failed its last attempt | Read the blocking reason and resolve the spec, credentials or dependency. Bullet Farm does not spend retries on a blocked receipt. The run's next action names what continues it now: **Resume** after you fixed the cause (it keeps the design and the passed units, starts only the stopped unit again, and the units that need it follow), the pending gate when its workflow still has one, otherwise **Abort** and dispatch the spec again. Rework reopens only a finished feature with a published change, so it never applies to an open run. |
| Preflight or the publication gate reports a forge configuration error | Set the named key (`rig.<name>.forge`, `.repository` or `.host`) in `<city>/.gc/bulletfarm.conf`; see [the forge interface](forge.md#a-rigs-forge). The gate pushes nothing and fails its step once, without retries. Once the setting is fixed, **Resume** (or `bulletfarm resume RUN`) runs the publication gate again on the verified run branch, with no agent work. |
| Preflight's `forge` or `forge-push` check, or the publication gate, reports that the forge or origin refused the credentials | Gates run with `HOME` set to the city and no terminal, so they read neither your shell's tokens nor a keychain-only login nor your global git configuration. Log the forge CLI in with a file-backed login (`gh auth login --insecure-storage`) or put a token in `<city>/.gc/bulletfarm/forge.env` (chmod 600), make the forge CLI the rig's own git credential helper for an https origin (or push over ssh with ssh-agent), and run preflight again; it checks the way gates run (see [push credentials](forge.md#push-credentials)). The gate fails its step once, without retries; **Resume** (or `bulletfarm resume RUN`) then publishes the verified revision with no agent work. |
| Preflight's `final_checks.NAME` check, or the final gate, reports that a final check cannot run on this host | The profile's integration or contract check needs a prerequisite (for example a container runtime) that the gate's environment lacks; see [final checks](profile.md#final-checks). Make the prerequisite available to gates and run preflight again, or mark the check `advisory = true` in `.bulletfarm/profile.toml` and approve the profile for runs dispatched afterwards. The gate pushes nothing and fails its step once, without retries; **Resume** (or `bulletfarm resume RUN`) then publishes the verified revision with no agent work. |
| Preflight's `gate-programs` check, or a gate, names a program gates do not find | Install it if it is missing. Then run `bulletfarm profile verify` from a shell that finds it: gates search that shell's folders from then on ([details](profile.md#the-environment-of-a-gate)). A step a gate stopped for it starts no further attempt; **Resume** when the run offers it. |
| Dispatch was interrupted after creating a run | **Resume** in the run, or `bulletfarm --city CITY resume RUN`. The original starting commit is retained. Legacy runs without one cannot be resumed. |
| A step failed after its last attempt | Read the gate error and fix its cause, then **Resume** (`bulletfarm resume RUN`, MCP `resume_run`). The run keeps its branch, worktree and finished work; only the failed step's remaining work runs again, and the confirmation says whether that spends tokens. |
| A harvested run reads **Checks failing** | The project's CI failed on the published draft. Open the run's Verification tab for each check and its link, then **Rework with these…** to send the failures to the Architect or Solo, or settle a false alarm on the forge. Consider adding the check to the project profile so the final gate finds it first. |
| Review feedback requires changes | On the run's **Draft & feedback** tab (`bulletfarm review-fixes RUN`) choose the comments and Code Review findings to address. One agent suits a small change; the dialog says when a full round is needed. New work is checked and published through the same gates. |
| A finished run fell behind its target branch, or should use a newly approved profile | Commit and push the approved profile to the target branch first, then **Update from BRANCH…** on the run (`bulletfarm update RUN`, MCP `update_run`). Tokens are spent only when the branches conflict. See [updating a run](worktrees.md#update-a-run-from-its-target-branch). |
| A run must stop | Use **Abort** or `bulletfarm abort RUN`. Preserve its history and inspect worktrees before cleanup. |
| `claude-trust` fails in preflight, or agents end right after they start | Claude Code has not been told to trust the repository. Run the command the line names once, choose "Yes, I trust this folder" and leave with `/exit`. |
| `agent-rules` fails in preflight | An instruction file, plugin or MCP server of your own reaches agents. The line names it and the command that keeps it out. |
| Bullet Farm was upgraded, or `city-pack` fails in doctor or preflight | Run `bulletfarm --city CITY upgrade-city` once its runs have finished, or **Health → Readiness → Move to installed version…**; see [Upgrade](install.md#upgrade). |
| Preflight's `profile-branch` check fails | The confirmed profile is not on the branch runs start from, so dispatch would refuse. Commit and push `.bulletfarm/profile.toml` there, or pull the branch's and confirm it with `bulletfarm profile verify` and `approve`. |
| The city's directory is gone | Follow [A city was lost](#a-city-was-lost). |
| A draft exists | Keep the feature worktree through PR/MR approval and merge. Use **Health → Stale worktrees** only for eligible closed work. |
| Spend is growing | Inspect **Guzzoline** by formula, run, unit, role and model. Configure model prices and budgets; missing prices or telemetry remain explicit rather than becoming zero cost. |
| Storage is growing | Inspect **Health** for measured database/artifact growth. Back up SQLite, clean eligible stale worktrees and, only when intended, reset derived history. |
| A remote device needs access | Enable LAN listening, restart the service and pair the device with a short-lived one-time QR/link. List and revoke paired devices in **Settings**. |
| The service is unhealthy | Run `bulletfarm health`, `bulletfarm-cc service status` and inspect the log path from `bulletfarm-cc service logs`. |

## A city was lost

The city's directory disappeared: deleted by hand, or by the system because it
was under `/tmp` (macOS removes files there after about three days without
access). Setup therefore refuses a city or worktree base in a temporary
directory, and preflight names one (`city-location`, `worktree-base`).

**What survives**, because it is in the rig or on the forge:

- the rig's bead store, `RIG/.beads`: every run and review with its state, its
  PR/MR and its published revision. **Do not delete it.** A new city adopts it;
- all commits: pushed branches on the forge, and the run and unit branches
  (`bulletfarm/run-…`, `bulletfarm/unit-…`) in the rig's clone;
- the project profile file, `RIG/.bulletfarm/profile.toml`.

**What is lost:** uncommitted work in run worktrees that were inside the city;
the confirmation of the profile; the rig's settings, provider and tier edits
and automations; token history, budgets, prices and paired devices; receipts,
and the findings of report-only reviews (a published review is on the forge).

**What to do, in this order:**

1. **Stop what still runs for the lost city.** `gc stop OLD-CITY` removes it
   from the supervisor. Then look for leftovers with
   `ps ax -o pid,command | grep OLD-CITY`: its control center (stop a service
   with `bulletfarm-cc service uninstall`), agent sessions, and its store
   servers (`bd db-proxy-child`, `dolt sql-server`), which `gc stop` can no
   longer stop. End those processes by number with `kill PID`. For the rig's own
   store run `bd dolt stop` in the rig.
2. **Create the city again, in a permanent directory, for the same rig path
   and under the same rig name**, which the recorded runs carry:
   `bulletfarm init --city NEW-CITY --rig-path RIG --rig-name NAME`.
   Setup adopts the rig's store and keeps its prefix. Do not start the city
   yet.
3. **Abort the runs that had not finished.** `bulletfarm --city NEW-CITY
   status` lists them; for each, `bulletfarm --city NEW-CITY abort RUN`. Their
   worktrees and gates went with the city, so they cannot be resumed, and a
   started city would send agents to them. Abort names the branches it keeps
   because their commits exist nowhere else (`Kept branch: …`); delete such a
   branch with `git -C RIG branch -D BRANCH` once you no longer need it.
4. **Confirm the profile again:** `bulletfarm --city NEW-CITY profile show`,
   `profile verify`, `profile approve`.
5. **Put your own settings back:** edits to `city.toml` and `providers.toml`,
   `.gc/bulletfarm/forge.env` if gates used a token, and the automations (a new
   one starts disabled). A change that was reviewed at its current revision is
   not reviewed again: the rig's store remembers it.
6. **Check and start:** `bulletfarm --city NEW-CITY preflight` until it is
   ready, then `gc start NEW-CITY`.
7. **Install the control center for the new city**
   (`bulletfarm-cc service install -city NEW-CITY`), set budgets and prices and
   pair your devices again.
8. **Dispatch the specs of the aborted runs again.** Finished runs need
   nothing: rework and review fixes check their branch out again.

**To lose less next time**, keep the city's `city.toml`, `pack.toml`,
`providers.toml` and `orders/` in a private Git repository (setup wrote a
`.gitignore` that leaves the rest out), copy `.gc/bulletfarm.conf` now and then,
and back up the history with `bulletfarm --city CITY db backup FILE`.

## Interfaces and references

Except for the host-only terminal, operator actions have CLI, panel and MCP
equivalents. The HTTP contract is `control-center/api/openapi.yaml`; MCP uses
Streamable HTTP at `/mcp`.

- [Install, upgrade, remove](install.md)
- [CLI and command selection](cli.md)
- [Pipeline design and plan format](design.md) · [Roles and receipts](roles.md)
- [Project profiles](profile.md) · [Repository rules](rules-catalogue.md)
- [Code Review](witness.md) · [Review and QA orders](orders.md)
- [Manual QA](manual-qa.md) · [Worktree lifecycle](worktrees.md)
- [Guzzoline accounting](guzzoline.md) · [Service, network and MCP](service.md)
- [Operator action/API parity](operator-actions.md)
