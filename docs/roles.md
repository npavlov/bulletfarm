# Pipeline roles

The roles of the pipeline track (full and direct flows), what
each is given, what it leaves behind, and the receipt its gate checks. Code Review
reviewers and the setup scout are other tracks and are not covered here.

Ground rules this follows (see `AGENTS.md`):

- An agent names a **tier**, never a model; the city's `providers.toml` maps
  `strong`, `standard` and `cheap` to models per harness, each with its
  reasoning effort (high, high, medium). A role that needs another effort
  sets `option_defaults.effort`; the operator's own effort settings never
  apply. `bulletfarm preflight` lists each role's model and effort.
- The tier is **fixed per role**. Every formula step routes to one known agent,
  and that agent's tier decides the model. Nothing in a design, a unit or a
  receipt names a tier or a model.
- **Strong plans, standard implements.** The architect selects the fixed implementation
  role and testing needs for each unit in the design. For Claude the tiers are
  Opus (`strong` and `standard`) and Sonnet (`cheap`); Fable and Haiku are not used
  (`docs/decisions/providers.md`).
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
and marks the omission. The record counts the calls the gate repeated while
the forge or the bead store was away ([profile.md](profile.md#when-the-forge-or-the-bead-store-does-not-answer)).
An operator's `retry-gate` updates the same record. Each new agent attempt has
its own.

A step that fails ends its workflow. The steps that follow one another in a
formula share a gc scope (`gc.on_fail = "abort_scope"`): the direct flow, the
design workflow, a unit with a Tester, Manual QA and Code Review. gc skips the
later ones, so no agent starts on work that is already lost, and
`bulletfarm resume` continues from the step that failed.


## The roster

| Role | Product name | gc agent | Tier | Steps it owns |
|---|---|---|---|---|
| Architect | Architect | `agents/architect` → `<rig>/bulletfarm.architect` | `strong` | design and revision |
| Design Reviewer | Design Reviewer | `agents/design-reviewer` → `<rig>/bulletfarm.design-reviewer` | `strong` | independent verdict on one design digest |
| Backend | Hand | `<rig>/bulletfarm.backend` | `standard` | service, storage or API unit |
| Frontend | Hand | `<rig>/bulletfarm.frontend` | `standard` | user interface unit |
| Fullstack | Hand | `<rig>/bulletfarm.fullstack` | `standard` | cohesive cross-layer change or shared tooling |
| Security | Hand | `<rig>/bulletfarm.security` | `standard` | authorization, secret handling or untrusted-input protection unit |
| Tester | Tester | `agents/tester` → `<rig>/bulletfarm.tester` | `standard` | acceptance tests in either flow |
| QA planner | AI Manual QA | `agents/qa-planner` → `<rig>/bulletfarm.qa-planner` | `standard` | criterion-linked browser/HTTP plan for one pinned revision |
| Manual QA executor | AI Manual QA | `agents/manual-qa` → `<rig>/bulletfarm.manual-qa` | `standard` | executes the unchanged plan and records observations |
| Solo implementer | Solo | `agents/solo` → `<rig>/bulletfarm.solo` | `standard` | whole spec in a direct run |
| Integrator | Integrator | `agents/integrator` → `<rig>/bulletfarm.integrator` | `cheap` | integrate |

Session usage records the actual specialist role, including Security. The four
implementation roles share the Hand receipt contract. Older designs retain
their original implementer pool.

## How a run uses them

```
Full     spec → architect clarify → [answers] → architect → design.md → independent design review → dispatch
         → Hands and unit gates → tester (where selected) → integrator → integrate gate → draft
Direct   spec → solo clarify → [answers] → solo → tester (where selected) → publication gate → draft
Manual   a passing review exposes design.md for approval; edits require re-review
Automatic   only the passing review gate invokes dispatch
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
| `design.md` | The architect's design, in the spec folder. | Design Reviewer, Hands, tester in full flow, integrator (architect writes it; on a re-plan it reads the old one and the return note) |
| Rules bundle | The rig's instructions from every harness's files (`AGENTS.md`, `CLAUDE.md`, `.cursor/rules`, …), normalized by the rules loader (bf-0bl.2) and injected into every prompt. Path-scoped rules stay path-scoped. | all |
| Project profile | The rig's profile (bf-0bl.3): surfaces (paths → area) and the build, test, lint, typecheck and format commands. Roles run these commands and no others. | all |
| Worktree | The run's worktree and branch, outside the rig (`lib/rig-dir.sh`). The rig's own checkout is never touched. | all (the architect only reads code there) |
| Run mode | `manual` or `automatic`. | architect, Design Reviewer |
| Receipt path | Where to write the receipt: `<bf.receipt_dir>/<claimed bead id>.json`, outside the worktree so it is never committed. | all |

### Receipts

A receipt is one JSON file a role writes when it finishes an attempt, at the
path its bead names. Then the role finishes its step with `lib/receipt.sh finish`,
which marks a blocked attempt as final and applies the run's token budget before
it closes the bead. The step's gate:

1. validates the receipt against `agents/<role>/receipt.schema.json` (JSON
   Schema 2020-12; the schemas avoid anything a `jq` checker could not
   express, so a gate does not need a schema library) with
   `bulletfarm-cc check-receipt`. Gas City runs the gate without the
   installer's environment, so the installed gate script pins the binary its
   installer found (`BULLETFARM_CC_BIN`, else `bulletfarm-cc` on `PATH`, else
   the pack's `bin/` or a checkout's `control-center/bin/`; `lib/cc-binary.sh`,
   which every script that runs `bulletfarm-cc` uses). With no binary at all
   the gate fails as a configuration error (exit 2, not the transient 75)
   and its output says how to install one or set `BULLETFARM_CC_BIN`;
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

### What verified each criterion

Hands, Solo and the Tester record in each `acceptance` entry what verified the
criterion, copied exactly as assigned (`bf.unit_acceptance`, or the spec in
the direct flow, where the Tester copies Solo's entries):

| Field | Receipt | Meaning |
|---|---|---|
| `acceptance[].commands` | Hand, Solo, Tester | `name`s of entries in the receipt's `commands` that ran for the criterion and passed, or `final_checks.NAME` for a final check of the profile that the final gate runs later. For a Hand or Solo an empty list means no test or command covers it |
| `acceptance[].test_ids` | Hand, Solo (optional), Tester (required) | the tests those commands ran for it |
| `manual_qa[].final_checks` | Tester | final checks that verify a reserved criterion when they pass at the final gate |

The role's gate rejects an entry that names a command the receipt does not
show passing, or a final check the profile does not declare, and says which.
The mapping is optional in the schema: a receipt without it is accepted, and
its criteria read "not recorded". The final gate turns the mapping into one
state per criterion ([what the run verified](profile.md#what-the-run-verified)).

---

## Clarifying questions (Architect and Solo)

Before the design (full flow) or the code (direct flow) the same role runs a
`clarify` step (`bf.action=clarify`, its own pool and tier). It reads the
spec, the rules and the code and changes no file. It asks only questions whose
answer changes the design, at most five, and none when the spec is clear
enough. The operator chooses at dispatch: `--questions ask` (the default) or
`--questions assume`, which removes the step at cook time so the agent records
its own assumptions instead. Re-plans and rework never ask again.

**Receipt** `bulletfarm/clarify/v1`, schema `agents/clarify.schema.json`
(shared by both roles; `lib/receipt.sh finish ... clarify ...`):

| Field | Meaning |
|---|---|
| `role` | `architect` or `solo`; must match the flow |
| `spec_dir` | absolute spec folder; must match the run |
| `notes` | findings the next step starts from (files, behavior, constraints) |
| `questions` | 0–5 of `{id: q1.., question, why, default}`; ids run q1, q2, … |

**Gate** (`lib/clarify-gate.sh`, then `design-flow.rb verify-clarify`):
writes `questions.json` beside the receipts and commits `questions.md` to the
run branch (private index, like the accepted design). With no questions it
closes the workflow's `answers` step at once and the run continues. Otherwise
the run's phase becomes `awaiting_answers` and the `answers` step stays open.

**The wait.** `answers` is a plain step between `clarify` and the next step,
routed to the suspended `unit-root` agent, so no session ever claims it, and
the next step needs it through an edge cooked into the workflow. `bulletfarm
answer` (panel, MCP `answer_run_questions`) records every answer, or the
proposed default for each one left empty with `--defaults`, commits
`questions.md` and closes the step; the previous phase is restored. A formula
`[steps.gate]` is not used: gc refuses it on a step with a check, and a
blocker added after cooking does not hold a graph workflow step (spikes on gc
1.5.1, bf-h5s.16.1).

**Next step.** The Architect, the Design Reviewer, Solo and the Tester read
`questions.md` first; its answers are binding
(`template-fragments/answers.template.md`). A Solo gate does not count what the
operator's answers and corrections committed as Solo's work.

**When an answer changes the spec.** `answer --spec PATH=FILE` commits new text
of spec files together with the answers, so every later step reads the corrected
criteria where it reads the spec. An answer that contradicts a criterion the
spec still has is never tested against the old text: the Architect lets the
unit's criteria follow the answer and names the replaced one under
`## Open questions`; Solo and the Tester stop with a blocked receipt that quotes
both.

**Corrections** (`lib/corrections.rb`, `bulletfarm correct`, `correctRun`). A
corrected answer, a fact or a spec file is appended to `corrections` in
`questions.json`, shown in `questions.md` beside the original answer, committed,
and numbered by `bf.answers_revision` on the run, which is written last: a
correction above that number was cut off and does not count. All of it happens
under the run's lock, as the gates do:

- the Architect's receipt names the revision its design follows
  (`answers_revision`). `receipt.sh finish` and the planning gate refuse an older
  one and print what changed; the gate records `bf.design_answers_revision`;
- a review in progress finishes. Its gate returns the design when the operator
  corrected it meanwhile, whatever the verdict, with the findings and the
  correction in one note;
- a design is never accepted while a correction is pending. A design that waits
  for approval is sent back by the correction itself;
- a direct run takes a correction only while its workflow has ended. Solo's
  passing gate records `bf.solo_answers_revision`, and `resume` starts with Solo
  when a correction is newer.

## Architect

**Purpose.** Turns a spec into a detailed technical design a Hand can
implement directly. It selects the responsible specialist and testing needs
from the system design.

**Tier.** `strong`. Independent design review uses the same fixed tier.

**Engaged.** Once at the start of every run (but see "Single-agent path"), and
again on a send-back with the person's note or Design Reviewer's material
findings on its bead.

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
     first), `role` (backend, frontend, fullstack or security) and `tester`
     (boolean); Security units also have explicit `security_acceptance` criteria;
   - why each specialist and independent testing step is needed;
   - **not needed**: work or roles considered and judged unnecessary, and why;
   - a token budget for the run;
   - open questions for a person, if any.
2. Its receipt, with `dispatch: null` in both modes. The planning gate validates
   the design and queues an independent review. Only a passing review gate can
   release Automatic dispatch; Manual dispatch additionally requires a person.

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
| `answers_revision` | when `questions.md` names one | the revision of the operator's corrections the design follows |
| `dispatch` | done | always `null`; dispatch belongs to the trusted review and approval gates |

The gate checks: `design.md` exists at `design_path` with that hash; the
plan checker accepts it and its units are exactly `unit_ids`; the architect
wrote nothing else (the worktree is clean, the spec folder differs only in
`design.md`); no unit bead exists yet in either mode. The independent review
workflow and its revision-bound receipt are recorded on the run.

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
  "dispatch": null
}
```

**Never.**

- Names a model or a tier, per unit or at all; asks for a stronger model.
- Writes any file except `design.md`: no code, no tests, no edits to the
  spec's own files or `source.md`, nothing in the worktree, nothing in the
  rig's checkout.
- Dispatches in either mode or engages Hands directly (no hand-made unit beads,
  no `gc sling`, no `gc.routed_to`).
- Commits, pushes, or writes to the forge.
- Adds scope the spec does not ask for, or splits work into more Hands than
  the spec needs: fewer is the default, and each extra Hand must be justified
  in the design.
- Leaves a unit without acceptance criteria or a surface.

---

## Design Reviewer

**Purpose.** Independently checks the Architect's `design.md` against the spec,
acceptance criteria, unit boundaries, dependencies, verification and staffing
before implementation. It never edits or dispatches.

**Tier.** `strong`, through the same provider mapping as every other role.

**Engaged.** Once for each new Architect revision and each edited operator
revision in Full flow. Direct flow, selected-unit rework and light rework do not invent a
design review. A verdict names the planning generation, ordered unit IDs and
full SHA-256 of the exact bytes reviewed.

A `pass` verdict has no findings. It releases Automatic implementation through
the trusted gate, or exposes the same digest for Manual approval. A `revise`
verdict contains only material findings with area, defect, evidence and required
change. The gate records the reason on the run, returns it to the Architect as a
new planning generation and terminates the obsolete review loop. The revised
design receives a new independent review. While the spec, the answers, the rules
and the code are the same as at the last verdict, the assignment names that
receipt and the exact design it judged (`bf.previous_review`,
`bf.previous_design`): the reviewer starts from the difference and rereads what
the changes touch. Otherwise, and the first time, the review is complete. A Manual edit invalidates the old pass and also
queues a fresh review.

**Receipt.** `agents/design-reviewer/receipt.schema.json`, with the common
envelope, `mode`, `spec_dir`, `design_path`, `design_sha256`,
`plan_generation`, `unit_ids`, `verdict` and `findings`. The gate checks all of
these against the current assignment and design. Review progress and return
output remain visible as ordinary run phases and durable gate records on the
CLI, panel and MCP. Session usage attributes this role independently of the
Architect.

---

## Hand (implementer)

**Purpose.** Implements exactly one unit of `design.md` in the run's
worktree, inside the unit's surface, and proves it with the project's own
commands.

**Tier.** `standard`. The design has already made the decisions; the Hand
carries them out. A failed unit gate re-engages the same tier, so the tier
is chosen to pass on the first attempt rather than to be the cheapest
(rationale in `docs/decisions/providers.md`).

**Engaged.** Once per unit, by the drain, when every unit in its `needs` has
passed its gate. Again, on the same tier, when its unit gate fails, up to the
unit step's attempt limit. A unit whose blocker failed is not started
(bf-h5s.9).

**Inputs.** Its unit (id, title, surface, acceptance, needs) from the unit
bead and `design.md`; a Security unit also has explicit `security_acceptance`
criteria. The assignment exposes the combined criteria as `bf.unit_acceptance`
and retains the protection criteria separately as `bf.security_acceptance`.
The whole `design.md` and spec folder supply context; the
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
| `acceptance` | done, ≥ 1 | `{criterion, met, evidence, commands, test_ids}` per ordinary and Security criterion of the unit; all `met` when done. `commands` and `test_ids` say [what verified it](#what-verified-each-criterion) |

The gate checks: the commits exist on the branch, carry the unit trailer and
change exactly `files`; every path outside the surface is declared; then it
runs the profile's commands for the unit's surface (bf-h5s.5) itself. Security
uses this same targeted check path and fixed standard-tier worktree mechanism; its
prompt adds trust-boundary and negative-case evidence. On pass the gate closes
the unit bead, so the convoy counts the unit as finished.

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
    { "criterion": "A saved note can be read back byte for byte.", "met": true, "evidence": "TestStoreRoundTrip", "commands": ["test"], "test_ids": ["TestStoreRoundTrip"] },
    { "criterion": "A crash mid-write never leaves a partial note.", "met": true, "evidence": "TestStoreAtomicWrite", "commands": ["test"], "test_ids": ["TestStoreAtomicWrite"] }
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
- The rule is "strong plans, standard implements, cheap assists". Integration
  is neither planning nor implementation; spending the strong tier on every
  run's last step would double the strong spend of a small run for little
  gain. When integration fails for a reason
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

**Merging the target branch.** When `bulletfarm update` meets a conflict, the
integrator (Solo in a direct run) claims a step with `bf.action=resolve_merge`
and follows `template-fragments/resolve-merge.template.md`: it commits the
resolved merge and writes a receipt only when it is blocked. The gate checks
the history, the merged profile, the accepted design and the project's checks,
then publishes to the same change.

**Who opens the draft: the integrate gate.** The integrator prepares; the
gate, after its checks pass, pushes the run branch and calls
`bf_forge_open_draft` (`lib/forge.sh`) with the receipt's title and
description, then records the PR/MR number and URL on the run as metadata
(`bf.pr_number`, `bf.pr_url`). Reasons:

- a draft appears only for a run whose every gate passed, including the
  verdict that every unit passed;
- forge writes happen in one deterministic place, as in Code Review ("the gate is
  the only thing that writes to the forge");
- the gate checks the rig's forge configuration before its checks and the
  push; an unusable setting fails the step once, as a hard failure that
  names the setting, instead of re-engaging the integrator
  (`docs/forge.md`, "A rig's forge");
- `open_draft` returns an existing PR/MR for the same branch, so a repeated call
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

The receipt follows `agents/tester/receipt.schema.json`.
A successful receipt records the tested head SHA, command exit codes, and
test identifiers, the commands that ran them, pass/fail result and observed evidence for each feature-local criterion. The optional `manual_qa` list records
remaining integration or end-to-end criteria, why they require Manual QA and
the final checks that would verify them.
When all criteria fall there, the receipt includes empty test and command
lists. The handoff does not start a QA run.
An observed mismatch is evidence for a blocked receipt. Missing inputs or
a skipped test cannot establish that a criterion passed. The tester keeps
test changes on the assigned branch and leaves product fixes to implementers.

Documentation work can be assigned as an ordinary unit.

## AI Manual QA planner and executor

AI Manual QA runs as a separate two-step formula after an explicit operator
request or an enabled draft-to-ready automation. Both roles use the `standard`
tier and work on the source feature's pinned published revision in the isolated
QA worktree. Neither changes feature code or writes to the forge.

The **QA planner** reads the spec, exact approved criteria and Tester handoff.
Before any product interaction it writes one scenario per criterion to
`agents/qa-planner/receipt.schema.json`: a unique stable ID, exact criterion,
`browser` or `http` driver, concrete action and expected observation. HTTP
actions use exactly `METHOD /path`. Its gate validates the source and QA run,
iteration, attempt, head and exact criterion coverage, then preserves the
validated plan and digest for the executor.

The **Manual QA executor** reads that unchanged plan. It uses the documented
HTTP driver for HTTP scenarios and real Playwright MCP browser interactions
for browser scenarios. Each recorded interaction names its scenario, claimed
iteration bead, execution attempt and exact action. Browser observations are
agent attestations; optional Playwright screenshots are separate artifacts with
paths and digests. One interaction cannot substantiate another scenario. Every
pass or fail cites its observed interaction IDs. An unavailable browser or
other unsupported driver produces `untested` with an exact reason, never a
simulated observation. A failed observed criterion is a completed QA result;
an input or environment blocker produces a blocked report.

The report schema is `agents/manual-qa/receipt.schema.json`. The final gate
rechecks the plan, source, head, criteria, evidence bindings and screenshot
artifacts, then releases the preview and exposes the report on the QA run and
its source feature. See [Manual QA](manual-qa.md).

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
their exit codes, and for each acceptance criterion in the spec the observed
evidence and [what verified it](#what-verified-each-criterion). A blocked receipt names the decision or input the run needs. When
enabled, the tester independently checks the implementation. Publication is
a gate action.

## Mapping to gc agents

| Role | Directory | Qualified name | Pool | Notes |
|---|---|---|---|---|
| Architect | `agents/architect/` | `<rig>/bulletfarm.architect` | 0–2 | writes and revises the design |
| Design Reviewer | `agents/design-reviewer/` | `<rig>/bulletfarm.design-reviewer` | 0–2 | independent revision-bound review |
| Hand specialists | `agents/backend/`, `agents/frontend/`, `agents/fullstack/`, `agents/security/` | `<rig>/bulletfarm.<role>` | 0–4 per pool | selected per design unit |
| Tester | `agents/tester/` | `<rig>/bulletfarm.tester` | 0–2 | selected per Full unit, optional for Direct |
| QA planner | `agents/qa-planner/` | `<rig>/bulletfarm.qa-planner` | 0–2 | criterion-linked plan before Manual QA execution |
| Manual QA executor | `agents/manual-qa/` | `<rig>/bulletfarm.manual-qa` | 0–2 | executes the validated browser/HTTP plan |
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
   Backend, Frontend, Fullstack or Security specialist. Security owns units
   implementing protections and carries explicit security acceptance criteria.
   The Architect includes a Tester for independent feature-local verification
   where needed. Direct flow uses Solo and offers a Tester by default. Manual QA
   starts on an explicit operator request or from an explicitly configured,
   enabled draft-to-ready automation.
7. **Independent design review precedes implementation in both Full modes.** A
   separate strong-tier reviewer binds its verdict to the design digest. Material
   findings return to the Architect for revision and re-review. Automatic starts
   on pass; Manual then waits for a person. Direct flow has no design review.
