# The architect's design

For a full-flow run, the architect writes `design.md` in the assigned spec
folder in the run worktree. A linked spec keeps `source.md` in that folder.
Read the spec and its linked material, scoped instructions, confirmed rig
profile and relevant code before writing the design. On a send-back, use the
person's note or the independent Design Reviewer's material findings to replace
the same file. The reviewed and approved design travels with the feature on the
run branch.

Start with a technical design a Hand can implement directly. Describe what
changes and why, components and files, interface and data shapes, failure
and compatibility cases, acceptance criteria and how to verify them. Record
unresolved questions for the operator. Explain why the proposed units can
be delivered independently or why a dependency is necessary.

Keep it proportional: a one-unit change of a few files fits in about a
hundred lines plus the plan. Decisions, contracts and risks belong in it;
pasted code, restated existing behaviour and repeated criteria do not
(criteria live in the plan's units).

Two sections have fixed headings, because the panel reads them for the
operator's decision summary: `## Summary` (what the change does, in a few
sentences) near the top, and `## Open questions`, listing anything a person
must settle or do before approving, most urgent first. Write "None." under
`## Open questions` when there is nothing. When an answer in `questions.md`
replaces a criterion of the spec, name both there; the unit's criteria follow
the answer. A revision also starts with
`## Revision N`, saying what changed and why.

## Final work plan

End the document with exactly one fenced JSON block tagged
`bulletfarm-plan`. The opening and closing fences start at the beginning
of their lines. Leave only whitespace after the closing fence.

```bulletfarm-plan
{
  "schema": 2,
  "token_budget": 24000,
  "not_needed": [
    {"work": "Storage migration", "reason": "The export reads the existing format."}
  ],
  "units": [
    {
      "id": "encoder",
      "role": "backend",
      "tester": true,
      "title": "Encode a record in the export format",
      "surface": ["export/encoder", "tests/export/encoder"],
      "acceptance": ["An empty field survives the export round trip."],
      "needs": []
    },
    {
      "id": "download",
      "role": "fullstack",
      "tester": false,
      "title": "Expose the export through the existing download command",
      "surface": ["commands/download/**", "tests/download/new-export"],
      "acceptance": ["Downloading two records emits both in input order."],
      "needs": ["encoder"]
    }
  ]
}
```

For each unit, assign `backend` for services, storage and programmatic
interfaces, `frontend` for user-facing interactions, `fullstack` for a cohesive
cross-layer change or shared tooling, or `security` for a unit implementing a
protection such as authorization, secret handling or validation of untrusted
input. Explain the choice in the technical design. A Security unit additionally
requires a nonempty `security_acceptance` array of explicit, observable
protection criteria; other roles omit that field. Those criteria are handed to
both the Security Hand and its selected Tester alongside ordinary `acceptance`.

Assign `tester: true` where an independent feature-local test can establish an
acceptance criterion. Each implementer still runs the profile checks for its
work. Manual QA of integrated behavior is on demand.
The number of assignments follows from the units. Dependencies between
units belong in `needs`.

`token_budget` is a positive whole-number estimate for the entire run.
`not_needed` records work considered unnecessary and a reason for each
decision. Unit IDs are unique and match `^[a-z0-9][a-z0-9-]*$`. Give
each unit a nonempty title, writable surface and observable acceptance
criteria. `needs` lists existing unit IDs and must form an acyclic graph.
Unit order in the file is preserved for the receipt.

A unit's surface covers paths in the confirmed profile. List a path
literally to claim an existing or new file. Use a glob to claim a group
of tracked files. Name planned additions literally so the checker can
include them before they exist. Globs also match these planned additions.
For example, `commands/download/**` claims tracked descendants and would
conflict with another unit claiming a new `commands/download/route`.
Every entry must resolve and each file may have only one owning unit.

## Check a design

Check a new Full design against the specialist roster:

```bash
bash lib/plan.sh json CITY RIG_NAME WORKTREE SPEC_DIR specialists
bash lib/plan.sh files CITY RIG_NAME WORKTREE SPEC_DIR specialists
```

Both forms validate the design against the confirmed profile in that
worktree. `SPEC_DIR` may be absolute or relative to the worktree. On
success, `json` returns the plan object in authored unit order and `files`
returns a map from each unit ID to its sorted writable file paths. Save
that ownership at dispatch so later work cannot change another unit's
assignment. A refused plan prints its reason on stderr.

## Review and revise

Every Full design next goes to an independent Design Reviewer on the strong
tier. It checks the spec, acceptance criteria, unit ownership, dependencies and
security staffing without editing or dispatching. Its receipt binds the verdict
to the planning generation and full SHA-256 of `design.md`. Material findings
return that exact revision to the Architect with the required changes, advance
the planning generation and require another review. The run retains the return
reason and review gate output for the CLI, panel and MCP.

A passing review releases an Automatic run to specialist dispatch. In Manual
mode it instead releases the reviewed design to the operator. Approval is
refused if the bytes differ from the passing verdict. Saving an operator edit
invalidates that verdict and queues a fresh independent review before approval.

Open the feature under **Runs** in the panel. Its technical design is editable
while the run awaits approval. Save edits to send that revision through review
again, approve the currently reviewed revision, or include a revision note to
send the design back to the Architect. Equivalent CLI operations are available
for the same rig:

```bash
bulletfarm design RUN --json
bulletfarm design RUN --file edited-design.md --if-sha256 DIGEST
bulletfarm approve RUN --if-sha256 DIGEST
bulletfarm send-back RUN --note 'Explain how existing entries keep their order.'
```

Saving compares the digest against the revision originally read, then checks
the edit with the same plan rules review and approval apply before it writes
anything: a refused edit leaves `design.md` as it was and queues nothing. A
saved edit always starts its independent review; if the review cannot be
queued, the previous revision is put back. Approval is offered (panel) and
accepted (CLI, MCP) only for the exact revision that passed review. Saving
an unchanged revision that never passed review starts its review. Approval
rechecks the entire design, its passing review digest and the confirmed profile,
commits the reviewed file on the run branch, and queues one isolated Hand per
unit. A send-back keeps the same spec and run worktree and passes the note to a
new planning attempt. Automatic runs proceed only after the same independent
review; neither the Architect nor its agent receipt can dispatch units.

## Start a run

Choose the rig in the CLI or select **Runs → New run** in the panel and enter a spec path or
link. **Settings → New features** remembers the default Manual or Automatic approval mode on this
device; every dispatch still confirms its own mode. Dispatch runs preflight, opens an isolated worktree at the rig's
configured default branch, checks the confirmed project profile and
queues the Architect. The run ID is its owned convoy in the rig's bead
store.

```bash
bulletfarm --rig widget dispatch specs/export --mode manual
bulletfarm --rig widget dispatch https://example.invalid/issues/4 --mode automatic
```

A folder uses the spec files tracked on the target branch. A standalone
Markdown file is copied to a folder of its own in the run. A link creates
a local folder with the URL in `source.md` for the harness to open.
The CLI prints a resume command if preparation fails after a run was created.
Retrying that command reuses the existing convoy, worktree and planning workflow.

## Dependencies and verification

The run groups units by their assigned specialist and whether they have a
Tester. Each group uses a native Gas City drain routed to that specialist’s
pool. A Backend and a Frontend assignment can run in parallel when their
units have no dependencies. The Integrator waits for the passing result of
every unit across the groups.

The build convoy tracks only units. Each `needs` entry also depends on a
success marker in the same rig store, outside that convoy. Gas City projects
this second dependency onto every step of the downstream unit. Only a
passing upstream gate closes the marker. An exhausted attempt or blocked
receipt leaves dependents waiting and marks the affected units as skipped,
with the failed unit recorded on each. Independent Hands can finish.
`bulletfarm resume` then starts only the failed units again; the passed ones
stay, and the dependents and the integration follow.

A unit starts from the code it needs. A unit with `needs` also waits for its
own ready marker. The gate of the last needed unit to pass merges the verified
heads of all of them into the dependent’s branch, records the result as its
`bf.base_commit` and closes the marker, so no agent merges them and only later
commits count as the unit’s own work. When two needed units conflict, the
dependent stops for a person with the paths named: resolve and commit the merge
in its worktree, then resume the run.

Full runs verify each specialist in its own checkout. For a unit assigned a Tester,
the unit passes after the Tester checks that branch and records every unit
criterion as observed or reserved for on-demand Manual QA. The Integrator
waits for every unit, merges the verified unit tips and prepares the
draft description. Its gate checks each merged tip, reruns the full profile,
pushes the verified Git object and records the draft URL on the run.

`--flow direct` starts Solo in the run worktree and skips the Architect and
unit convoy. The final gate publishes after Solo and the optional Tester
pass. Choose `--no-tester` to omit the Direct flow’s Tester.

## Run the native fixture

`BF_TEST_PIPELINE_LIVE=1 tests/run.sh pipeline` creates a disposable city,
rig and bare Git remote under the system temporary directory. Fixture workers
produce real attempt receipts. The native control dispatcher executes the
plan, independent design review, Backend and Security Hand gates, Tester and
integration. The test checks the workflow
verdict, the remote Git revision and a single recorded draft call through
the offline forge. It requires gc, bd, Dolt, Go and the pack's shell tools.

## Rework a published feature

Use `bulletfarm rework RUN --note "Explain the required change"`, the
finished run's **Rework** panel, or the `rework_run` MCP tool. Full runs
return to the Architect with that note, then pass through independent review
and the original manual or automatic approval setting. Supply a repeated `--unit ID` to send just
those units back through the Hands, configured Tester and Integrator.
Their published prerequisites remain in the base commit. Direct runs send
the note to Solo and retain the original Tester setting.

### One agent or a full round

`--light` (**One agent** in the panel, `light` in the API and MCP) has Solo alone
make the change on the run branch of a full run. There is no Architect, design
review, unit or Tester in that round, and `design.md` stays as it is. The
profile's checks, the final checks and the publication gate run as always, and
the same PR or MR is updated. It suits findings of a Code Review and other small
changes the design already covers.

Choose the full round when the change

- needs a new or a different unit, or work by several specialists;
- changes an interface or data shape the design settles;
- needs a decision the design does not contain, or makes `design.md` wrong;
- needs an independent review of the design or an independent Tester.

Solo stops with a blocked receipt when it meets one of these. A direct run works
with one agent in every round, so `--light` changes nothing there.

### Change an acceptance criterion

When the feedback changes what counts as done, say so:

```sh
bulletfarm rework RUN --light --note "Export at most 500 rows" \
  --criterion "The export has every row" --becomes "The export has the first 500 rows"
```

Give the criterion as `bulletfarm show RUN` prints it, and repeat the pair for
each one. In the panel tick **This changes an acceptance criterion**; in the API
and MCP pass `criteria`. A criterion that the run does not have is refused, and
with `--unit` so is one of a unit you did not select.

The spec and `design.md` keep the original. The run records each change with its
original, round and time, and `criteria-changes.md` in the spec folder, committed
before any agent starts, says the same in the PR or MR. The agents and the Tester
work by the new text. The final gate refuses a receipt that reports the old text
or leaves the changed criterion out, and evidence gathered for the old text no
longer counts. `show`, the Verification tab and `get_run` (`criteriaChanges`)
list the changes. Aborting the rework also takes its changes back.

To bring a published run up to date with its target branch without new
feedback, [update it](worktrees.md#update-a-run-from-its-target-branch).

Rework reopens the source convoy and uses the existing feature branch.
It verifies the published head, preserves previous assignments and records
the note and selection per round. An active request with matching arguments
returns the same workflow. The final gate checks the current PR or MR still
references the expected branch and revision before its fast-forward push.
