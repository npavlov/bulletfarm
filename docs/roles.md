# Pipeline roles

The roles of the pipeline track (full and direct flows), what
each is given, what it leaves behind, and the receipt its gate checks. Witness
reviewers and the setup scout are other tracks and are not covered here.

Ground rules this follows (see `AGENTS.md`):

- An agent names a **tier**, never a model; the city's `providers.toml` maps
  `strong`, `standard` and `cheap` to models per harness.
- The tier is **fixed per role**. Every formula step routes to one known agent,
  and that agent's tier decides the model. Nothing in a design, a unit or a
  receipt names a tier or a model.
- **Strong plans, cheap implements.** The architect selects the fixed implementation
  role and testing needs for each unit in the design.
- **No automatic escalation.** A failed gate re-engages the same agent on the
  same tier, up to the step's attempt limit; then the run fails and a person
  decides.
- **Every token is attributed** to run → unit → role → model. A role never
  reports tokens itself: usage is read from each session's transcript
  (bf-c5s.1) and joined to the bead the session claimed, which carries
  `bf.run_id` and, for a Hand, `bf.unit_id`. The role is the agent; the model
  is the agent's tier on the session's harness.

## Gate output on retries

Each pipeline check saves its standard output, standard error and exit code
on a closed bead before Gas City processes the verdict. This query shows
the attempts for a run.

```sh
gc bd list --all --metadata-field bf.kind=gate_attempt --metadata-field bf.run_id=RUN --limit 0 --json
```

Each record identifies the workflow, step, unit when relevant and attempt
number. Both the run detail and the retrying agent read these beads, which
survive workflow cleanup. A long stream retains its first and last 4 KiB
and marks the omission. An infrastructure retry updates the same attempt
and counts the previous infrastructure failures. Each new agent attempt
has its own record.


## The roster

| Role | Product name | gc agent | Tier | Steps it owns |
|---|---|---|---|---|
| Architect | Architect | `agents/architect` → `<rig>/bulletfarm.architect` | `strong` | design (and, in automatic mode, dispatch) |
| Backend | Hand | `<rig>/bulletfarm.backend` | `cheap` | service, storage or API unit |
| Frontend | Hand | `<rig>/bulletfarm.frontend` | `cheap` | user interface unit |
| Fullstack | Hand | `<rig>/bulletfarm.fullstack` | `cheap` | cohesive cross-layer change or shared tooling |
| Tester | Tester | `agents/tester` → `<rig>/bulletfarm.tester` | `standard` | acceptance tests in either flow |
| Solo implementer | Solo | `agents/solo` → `<rig>/bulletfarm.solo` | `standard` | whole spec in a direct run |
| Integrator | Integrator | `agents/integrator` → `<rig>/bulletfarm.integrator` | `cheap` | integrate |

Session usage records the actual specialist role. The three implementation
roles share the Hand receipt contract. Older designs retain their original
implementer pool.

## How a run uses them

```
Full     spec → architect → design.md → dispatch → Hands and unit gates
         → tester (where selected) → integrator → integrate gate → draft
Direct   spec → solo → tester (where selected) → publication gate → draft
Manual   dispatch waits for approval of design.md
Automatic   the architect invokes dispatch after writing design.md
```

The build mechanism (unit beads, convoy, `drain`, verdict gate on integrate)
is `docs/decisions/dynamic-roster.md`. The spike routed `integrate` to the
architect; it moves to the integrator.

## Shared contract

### Inputs every role gets

The claimed bead names everything; a role never guesses a path.

| Input | What it is | Who reads it |
|---|---|---|
| Spec folder | Absolute path of a folder of one or more files (text, notes, images) describing one feature. For a linked spec the folder holds `source.md` with the link, and the harness opens it. | all |
| `design.md` | The architect's design, in the spec folder. | Hands, tester in full flow, integrator (architect writes it; on a re-plan it reads the old one and the send-back note) |
| Rules bundle | The rig's instructions from every harness's files (`AGENTS.md`, `CLAUDE.md`, `.cursor/rules`, …), normalized by the rules loader (bf-0bl.2) and injected into every prompt. Path-scoped rules stay path-scoped. | all |
| Project profile | The rig's profile (bf-0bl.3): surfaces (paths → area) and the build, test, lint, typecheck and format commands. Roles run these commands and no others. | all |
| Worktree | The run's worktree and branch, outside the rig (`lib/rig-dir.sh`). The rig's own checkout is never touched. | all (the architect only reads code there) |
| Run mode | `manual` or `automatic`. | architect |
| Receipt path | Where to write the receipt (`bf.receipt_path` on the bead), outside the worktree so it is never committed. | all |

### Receipts

A receipt is one JSON file a role writes when it finishes an attempt, at the
path its bead names. Then the role closes its step bead. The step's gate:

1. validates the receipt against `agents/<role>/receipt.schema.json` (JSON
   Schema 2020-12; the schemas avoid anything a `jq` checker could not
   express, so a gate does not need a schema library);
2. checks the receipt against the world: files, commits, beads (per role
   below), and runs the profile's commands itself: a receipt is the role's
   account, never the verdict;
3. records the receipt on the step bead as metadata `bf.receipt`, so live
   state stays in beads and the control center reads it from there.

Every receipt has the same envelope:

| Field | Type | Meaning |
|---|---|---|
| `receipt` | const `bulletfarm/<role>/v1` | schema id and version |
| `role` | const, the role id | |
| `run_id` | string | `bf.run_id` of the claimed bead |
| `bead_id` | string | the claimed step bead |
| `attempt` | integer ≥ 1 | `gc.attempt` of the bead, 1 when absent |
| `status` | `done` \| `blocked` | |
| `summary` | string | for a person and for the next role |
| `blocked_reason` | string | required when `status` is `blocked` |

`blocked` means "I cannot finish, and trying again will not help" (the spec
contradicts itself, a link cannot be opened, a unit depends on behaviour no
unit provides). The gate fails on it. Recommendation for the gate scripts
(bf-h5s.5): a `blocked` receipt fails the step **without** a retry, because a
re-run on the same tier will hit the same wall; a person reworks or aborts.
Missing, unparsable or invalid receipts fail the attempt and are retried like
any failed check.

A role never reports tokens, cost or its own model in a receipt.

---

## Architect

**Purpose.** Turns a spec into a detailed technical design a cheap model can
implement directly. It selects the responsible specialist and testing needs
from the system design.

**Tier.** `strong`. It is the one place the strong model is spent.

**Engaged.** Once at the start of every run (but see "Single-agent path"), and
again on a send-back (re-plan, bf-h5s.3.5) with the person's note on its bead.

**Inputs.** Spec folder (and the linked source, if any); the rules bundle; the
project profile; the worktree, read-only, to study the code; the run mode;
on a re-plan, the previous `design.md` and the send-back note.

**Outputs.**

1. `design.md` in the spec folder: a detailed technical design. Re-planning
   replaces it; there is no other design or plan artifact. The prose and the closing
   `bulletfarm-plan` JSON block follow [the design format](design.md).
   Include:
   - the design itself: approach, interfaces and data shapes, what changes
     where, risks and how the result is verified;
   - a machine-readable **units** section, one entry per Hand: `id`
     (`^[a-z0-9][a-z0-9-]*$`, unique), `title`, `surface` (paths or globs the
     unit may change; units' surfaces do not overlap), `acceptance` (criteria
     a gate or a person can check), `needs` (ids of units that must pass
     first), `role` (backend, frontend or fullstack) and `tester` (boolean);
   - why each specialist and independent testing step is needed;
   - **not needed**: work or roles considered and judged unnecessary, and why;
   - a token budget for the run;
   - open questions for a person, if any.
2. In **automatic** mode only: the dispatch. Once `design.md` is written, the
   architect engages the Hands itself by running the pipeline's dispatch
   command (bf-h5s.4.1) on its design — the same command the approve verb runs
   in manual mode. The dispatch command validates the design (the plan checker,
   bf-h5s.3.2) before it creates anything; if it refuses, the architect fixes
   `design.md` and runs it again within the same attempt.
3. Its receipt.

In **manual** mode the architect stops after `design.md`; the run waits for a
person to read, edit and approve, and the approve verb dispatches.

**Receipt.** `agents/architect/receipt.schema.json`.

| Field | Required | Meaning |
|---|---|---|
| envelope | always | see above, `role` = `architect` |
| `mode` | always | `manual` \| `automatic`, copied from the bead |
| `spec_dir` | always | absolute path of the spec folder |
| `design_path` | done | `<spec_dir>/design.md` |
| `design_sha256` | done | hash of `design.md` as left; a later edit by a person is visible |
| `replanned` | no | true when an earlier `design.md` was replaced |
| `unit_ids` | done | unit ids in the order written, ≥ 1, unique |
| `single_agent` | done | true ⇔ exactly one unit |
| `questions` | no | open points for a person (also in `design.md`) |
| `dispatch` | done | `null` in manual mode; `{convoy_id, workflow_id}` in automatic mode |

The gate checks: `design.md` exists at `design_path` with that hash; the
plan checker accepts it and its units are exactly `unit_ids`; the architect
wrote nothing else (the worktree is clean, the spec folder differs only in
`design.md`); in automatic mode the convoy exists and its unit beads match
`unit_ids`; in manual mode no unit bead exists for the run.

```json
{
  "receipt": "bulletfarm/architect/v1",
  "role": "architect",
  "run_id": "run-7k2",
  "bead_id": "wd-3fq",
  "attempt": 1,
  "status": "done",
  "summary": "Notes are stored as one file each under --notes-dir and served read-only over HTTP. Three units: storage and the flag in parallel, handlers after storage. No migration and no UI work needed.",
  "mode": "automatic",
  "spec_dir": "/home/dev/specs/notes-command",
  "design_path": "/home/dev/specs/notes-command/design.md",
  "design_sha256": "9f2c4e1a7b3d5f6e8a0b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f",
  "replanned": false,
  "unit_ids": ["storage", "cli", "handlers"],
  "single_agent": false,
  "questions": [],
  "dispatch": { "convoy_id": "wd-9xa", "workflow_id": "wd-9xb" }
}
```

**Never.**

- Names a model or a tier, per unit or at all; asks for a stronger model.
- Writes any file except `design.md`: no code, no tests, no edits to the
  spec's own files or `source.md`, nothing in the worktree, nothing in the
  rig's checkout.
- Dispatches in manual mode, or engages Hands any other way than the dispatch
  command (no hand-made unit beads, no `gc sling`, no `gc.routed_to`).
- Commits, pushes, or writes to the forge.
- Adds scope the spec does not ask for, or splits work into more Hands than
  the spec needs: fewer is the default, and each extra Hand must be justified
  in the design.
- Leaves a unit without acceptance criteria or a surface.

---

## Hand (implementer)

**Purpose.** Implements exactly one unit of `design.md` in the run's
worktree, inside the unit's surface, and proves it with the project's own
commands.

**Tier.** `cheap`. The design has already made the decisions; the Hand
carries them out.

**Engaged.** Once per unit, by the drain, when every unit in its `needs` has
passed its gate. Again, on the same tier, when its unit gate fails, up to the
unit step's attempt limit. A unit whose blocker failed is not started
(bf-h5s.9).

**Inputs.** Its unit (id, title, surface, acceptance, needs) from the unit
bead and `design.md`; the whole `design.md` and spec folder for context; the
rules bundle; the project profile; the worktree and branch; on a retry, the
previous gate's failure output.

**Outputs.**

- Commits on the branch its bead names, touching only its surface unless a
  path is declared in `outside_surface`. Each commit carries the trailer
  `Bulletfarm-Unit: <unit id>`, so the integrator and the panel can find a
  unit's commits. Only the unit's own paths are staged and committed
  (`git add <paths>` and `git commit -- <paths>`, never `git add -A` or
  `git commit -a`), because parallel Hands may share the run worktree.
- Its receipt.

**Receipt.** `agents/implementer/receipt.schema.json`.

| Field | Required | Meaning |
|---|---|---|
| envelope | always | `role` = `implementer` |
| `unit_id` | always | the unit's id |
| `worktree` | always | absolute path worked in |
| `branch` | always | branch the commits are on |
| `commits` | done, ≥ 1 | `{sha, subject}`, full SHAs, oldest first |
| `files` | done, ≥ 1 | `{path, status, old_path?}`, relative to the worktree; `status` as in the forge's File shape |
| `outside_surface` | done | `{path, why}` for every changed path outside the surface; `[]` when none |
| `commands` | done | `{name, command, exit_code}`: profile commands run on the last pass; all 0 when done |
| `acceptance` | done, ≥ 1 | `{criterion, met, evidence}` per criterion of the unit; all `met` when done |

The gate checks: the commits exist on the branch, carry the unit trailer and
change exactly `files`; every path outside the surface is declared; then it
runs the profile's commands for the unit's surface (bf-h5s.5) itself. On pass
it closes the unit bead, so the convoy counts the unit as finished.

```json
{
  "receipt": "bulletfarm/implementer/v1",
  "role": "implementer",
  "run_id": "run-7k2",
  "bead_id": "wd-4c1",
  "attempt": 2,
  "status": "done",
  "summary": "Added the note store: one file per note under the notes directory, atomic writes, list sorted by creation time.",
  "unit_id": "storage",
  "worktree": "/home/dev/city/worktrees/widgets/run-7k2",
  "branch": "bulletfarm/notes-command",
  "commits": [
    { "sha": "4b825dc642cb6eb9a060e54bf8d69288fbee4904", "subject": "Store notes as files under the notes directory" }
  ],
  "files": [
    { "path": "internal/notes/store.go", "status": "added" },
    { "path": "internal/notes/store_test.go", "status": "added" },
    { "path": "go.sum", "status": "modified" }
  ],
  "outside_surface": [
    { "path": "go.sum", "why": "The store uses the standard library only, but the module tidy step rewrote a checksum line." }
  ],
  "commands": [
    { "name": "build", "command": "make build", "exit_code": 0 },
    { "name": "test", "command": "make test", "exit_code": 0 }
  ],
  "acceptance": [
    { "criterion": "A saved note can be read back byte for byte.", "met": true, "evidence": "TestStoreRoundTrip" },
    { "criterion": "A crash mid-write never leaves a partial note.", "met": true, "evidence": "TestStoreAtomicWrite" }
  ]
}
```

**Never.**

- Changes a path outside its surface without declaring it; touches another
  unit's surface.
- Edits `design.md`, the spec folder, the project profile, the rules files,
  or the gate scripts; weakens, skips or deletes tests to make a gate pass.
- Stages or commits other people's changes (`git add -A`, `git commit -a`),
  rewrites history (`rebase`, `reset`, `--amend` of a commit it did not make
  in this attempt), pushes, or writes to the forge.
- Closes the unit bead (its gate does) or any bead but its own step bead.
- Re-plans: a unit it cannot implement as designed is `blocked`, with the
  reason, not quietly redesigned.
- Asks for, or switches to, another model.

---

## Integrator

**Purpose.** Turns the passed units into one branch and one draft PR/MR a
person can review: every unit's commits on the run branch, the project's
commands green on the whole, and a title and description written from the
spec, the design and the Hands' receipts.

**Tier.** `cheap`. Reasons:

- The decisions are made. The design fixed the shape, the plan checker kept
  surfaces apart, and every unit has passed its own gate, so integration is
  mostly assembly; conflicts are rare and confined to seams.
- The description is a summary of structured inputs (design, receipts,
  acceptance evidence), which the cheap tier does well.
- The rule is "strong plans, cheap implements". Integration is not planning;
  spending the strong tier on every run's last step would double the strong
  spend of a small run for little gain. When integration fails for a reason
  only a redesign can fix, the answer is a send-back to the architect by a
  person, not a stronger integrator (no automatic escalation).
- The spike routed `integrate` to the architect (strong) only because the toy
  had no integrator; that is not a decision to keep.

**Engaged.** Once per run, after the drain, through the build formula's
`integrate` step. Again, on the same tier, when the integrate gate fails for a
retryable reason. It runs on the single-agent path too.

**Inputs.** The run's worktree, run branch and target branch; the spec
folder and `design.md`; every Hand's receipt (from the unit step beads); the
rules bundle; the project profile.

**Outputs.**

- The run branch holding every unit's commits. When units share the run
  branch this is a check; when they were built on unit branches it merges
  them in `needs` order. Its own commits (merges, conflict resolutions, seam
  fixes such as wiring two units together) carry the trailer
  `Bulletfarm-Unit: integrate`.
- The PR/MR title, and the description as a markdown file outside the
  worktree: what the spec asked, what the design chose, one section per unit
  with its acceptance evidence, what was judged unnecessary, open questions.
- Its receipt.

**Who opens the draft: the integrate gate.** The integrator prepares; the
gate, after its checks pass, pushes the run branch and calls
`bf_forge_open_draft` (`lib/forge.sh`) with the receipt's title and
description, then records the PR/MR number and URL on the run as metadata
(`bf.pr_number`, `bf.pr_url`). Reasons:

- a draft appears only for a run whose every gate passed, including the
  verdict that every unit passed;
- forge writes happen in one deterministic place, as in Witness ("the gate is
  the only thing that writes to the forge");
- `open_draft` returns an existing PR/MR for the same branch, so a retried gate
  cannot open two.

**Receipt.** `agents/integrator/receipt.schema.json`.

| Field | Required | Meaning |
|---|---|---|
| envelope | always | `role` = `integrator` |
| `worktree` | always | the run's worktree |
| `branch` | always | the run branch |
| `base_branch` | always | the target branch |
| `head_sha` | done | tip the integrator left; the gate refuses a branch that moved |
| `units` | done, ≥ 1 | `{unit_id, commits[]}` for every unit, as on the run branch |
| `integration_commits` | done | `{sha, why, paths[]}` for the integrator's own commits; `[]` when none |
| `commands` | done | profile commands run on the whole branch; all 0 when done |
| `pr` | done | `{title, body_path}` |

The gate checks: every unit of the run passed (the drain's verdict, as the
spike's `units-verdict.sh`); `units` names exactly the run's units and each
commit is on the branch; the integrator's own commits touch only the paths
they declare; the branch tip is `head_sha`; the profile's commands pass on
the whole branch; then it pushes and opens the draft.

```json
{
  "receipt": "bulletfarm/integrator/v1",
  "role": "integrator",
  "run_id": "run-7k2",
  "bead_id": "wd-5h8",
  "attempt": 1,
  "status": "done",
  "summary": "All three units are on the run branch; one seam fix registers the notes handler with the router.",
  "worktree": "/home/dev/city/worktrees/widgets/run-7k2",
  "branch": "bulletfarm/notes-command",
  "base_branch": "main",
  "head_sha": "9c7e3a1f2b4d6c8e0a1b3d5f7e9c2a4b6d8f0e1c",
  "units": [
    { "unit_id": "storage", "commits": ["4b825dc642cb6eb9a060e54bf8d69288fbee4904"] },
    { "unit_id": "cli", "commits": ["1d3f5b7a9c0e2f4a6b8d0c1e3f5a7b9d2c4e6f8a"] },
    { "unit_id": "handlers", "commits": ["7a9c1e3f5b2d4f6a8c0e1d3b5f7a9c2e4b6d8f0a"] }
  ],
  "integration_commits": [
    { "sha": "9c7e3a1f2b4d6c8e0a1b3d5f7e9c2a4b6d8f0e1c", "why": "Register the notes handler with the router; neither unit owned the router file.", "paths": ["cmd/server/routes.go"] }
  ],
  "commands": [
    { "name": "build", "command": "make build", "exit_code": 0 },
    { "name": "test", "command": "make test", "exit_code": 0 },
    { "name": "lint", "command": "make lint", "exit_code": 0 }
  ],
  "pr": { "title": "Add a notes command that stores notes on disk and serves them over HTTP", "body_path": "/home/dev/city/.gc/runs/run-7k2/pr-body.md" }
}
```

**Never.**

- Re-implements or redesigns a unit, or integrates a run in which a unit
  failed: a fix bigger than a seam is `blocked`, and a person decides.
- Pushes, force-pushes, opens or edits the PR/MR, or writes to the forge in
  any other way: the gate does.
- Rewrites the Hands' commits (squash, rebase with edits, amend).
- Edits `design.md`, the spec folder, the profile, the rules, or tests to make
  the branch pass.
- Asks for, or switches to, another model.

---

## Tester

In Full, the Architect selects independent testing per unit. In Direct,
the Tester runs by default and the operator can omit it with `--no-tester`. It reads the original acceptance
criteria, the assigned implementation and the rig's profile. In a full
run it also reads `design.md`. It exercises behavior observable in the assigned feature worktree and runs
focused checks from the profile. Integration and end-to-end scenarios go to
on-demand Manual QA, which exercises the finished feature hands-on. The tested
revision must contain the implementation changes being evaluated.

The receipt at `bf.receipt_path` follows `agents/tester/receipt.schema.json`.
A successful receipt records the tested head SHA, command exit codes, and
test identifiers, pass/fail result and observed evidence for each feature-local criterion. The optional `manual_qa` list records
remaining integration or end-to-end criteria and why they require Manual QA.
When all criteria fall there, the receipt includes empty test and command
lists. The handoff does not start a QA run.
An observed mismatch is evidence for a blocked receipt. Missing inputs or
a skipped test cannot establish that a criterion passed. The tester keeps
test changes on the assigned branch and leaves product fixes to implementers.

Documentation work can be assigned as an ordinary unit.

## Single-agent path

When the architect judges the spec small enough, `design.md` has exactly one
unit whose surface covers the whole change and says "single agent"; the
receipt has `single_agent: true`. Nothing else changes: dispatch creates one
unit bead, the drain runs one Hand with one unit gate, and the integrator
still runs and its gate opens the draft (bf-h5s.2.5). It is the same formula
with N = 1, not a separate path.

## Solo

An operator selects `--flow direct` at dispatch to give the whole spec to
one Solo agent. Solo reads the spec folder in the assigned worktree, opens
linked sources, follows the rig's rules and uses the profile's commands.
It implements and tests the change on the run branch. The direct flow skips
the architect, `design.md`, unit beads and the Hand drain.

The gate reads `agents/solo/receipt.schema.json`. A successful receipt
identifies the branch and worktree, commits, changed files, commands with
their exit codes, and observed evidence for each acceptance criterion in the
spec. A blocked receipt names the decision or input the run needs. When
enabled, the tester independently checks the implementation. Publication is
a gate action.

## Mapping to gc agents

| Role | Directory | Qualified name | Pool | Notes |
|---|---|---|---|---|
| Architect | `agents/architect/` | `<rig>/bulletfarm.architect` | 0–2 | existing; prompt and description updated |
| Hand specialists | `agents/backend/`, `agents/frontend/`, `agents/fullstack/` | `<rig>/bulletfarm.<role>` | 0–4 per pool | selected per design unit |
| Tester | `agents/tester/` | `<rig>/bulletfarm.tester` | 0–2 | selected per Full unit, optional for Direct |
| Solo | `agents/solo/` | `<rig>/bulletfarm.solo` | 0–2 | direct flow |
| Integrator | `agents/integrator/` | `<rig>/bulletfarm.integrator` | 0–2 | new; needs a `[[pack.requires]]` entry in `pack.toml` |

Each directory holds `agent.toml` (tier only, never a model), the prompt
outline `prompt.template.md` (full prompts: bf-h5s.2.2–2.4) and
`receipt.schema.json`. The spike's `unit-root` parking agent (workaround for
gastownhall/gascity#6461) is not a role: it never runs, has no prompt worth
the name, and belongs to the pipeline formula work (bf-h5s.4, bf-h5s.10).

## Owner decisions (2026-12-04)

The open questions this document raised are answered; AGENTS.md has the rules.
Where a section above says otherwise, these win, and the sections are to be
brought in line when the roles are next worked on (bf-h5s.2).

1. **Two flows, chosen by the operator at dispatch** (`--flow full`, the
   default, or `--flow direct`). Full: architect → hands → tester →
   integrator. Direct: no design, no plan — a new **solo** role on the
   `standard` tier implements the whole spec, then the tester checks it. The
   single-agent path above (one unit planned by the architect) still exists
   inside the full flow.
2. **The integrate gate pushes and opens the draft**, not the integrator.
3. **One branch per run, one worktree per unit.** Each unit's gate sees only
   that unit's changes; the integrator merges the unit branches into the run
   branch, where the full checks run.
4. **The spec folder lives in the rig's repository** (e.g. `specs/<feature>/`);
   the run works on it in its worktree, and `design.md` is committed with the
   code and is part of the PR.
5. **A `blocked` receipt stops the step at once** and goes to a person.
6. **The Architect assigns Full-flow roles in the design.** Each unit has a
   Backend, Frontend or Fullstack specialist. The Architect includes a Tester
   for independent feature-local verification where needed. Direct flow uses
   Solo and offers a Tester by default. Manual QA is always on demand.
