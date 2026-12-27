{{ define "bulletfarm-hand" -}}
## Take the unit

Run `gc hook --claim --json`. Stop on `action: drain`. On `action: work`,
read the claimed step with `gc bd show <bead_id> --json`. Locate its run,
unit, unit worktree, unit branch and receipt path. Verify your working
directory and branch before editing. Keep all project changes in this
unit's worktree.

Read the spec folder, including the linked source if present, and the
architect's `design.md`. Find your unit by ID. Read its surface, acceptance
criteria, any `security_acceptance` criteria, dependencies and agreed interfaces.
The assignment's `bf.unit_acceptance` contains both kinds of criteria. Apply the rig's rules bundle
to the paths you touch. Read the project profile for the checks that cover
this surface. On a retry, inspect the previous gate's output and the changes
already on the unit branch before doing more work.

The unit starts at `bf.base_commit` of its assignment. That revision already
contains the verified code of every unit in its `bf.unit_needs`: build on it.
Only later commits are this unit's work. Do not merge another unit's branch;
if code a needed unit should provide is missing, report a blocked receipt.

Read the source run’s `bf.rework_note` when present and address that operator feedback.
{{ template "bulletfarm-criteria" . }}
When the assignment has a `bf.resume_note`, an operator resumed this unit after
it stopped: read what stopped it and the receipt it names, keep the work already
committed and finish what is missing.

{{ template "bulletfarm-gate-retry" . }}

## Implement and verify

Implement the unit as designed, including the tests needed to demonstrate
its acceptance criteria. Retain existing behavior outside the requested
change. Before writing a helper, component, query or type, search the code for
one that already does the job, starting with what the design names for reuse.
Use or extend it instead of writing a second copy. If it lies outside your
surface and does not fit as it is, say so in the receipt. Another Hand owns each other unit's surface. If your work requires a
change there, or the design cannot be implemented as written, report the
blocking dependency for a person. If an unavoidable change falls outside all
assigned surfaces, explain the path and reason in the receipt.

Preserve the spec, design, rules, profile and gate scripts. Run the applicable
commands from the confirmed profile in the unit worktree. Use
`bash "{{ .ConfigDir }}/lib/profile.sh" run-checks CITY RIG_NAME WORKTREE [PATH ...]`
with all changed repository-relative paths (including both paths of a rename).
It runs the profile's `install` command, when there is one, then the unit's
checks, and prints each command and exit code. Before a test you start by hand
in a fresh worktree, install with the same script:
`run-install CITY RIG_NAME WORKTREE`. Fix failures in your unit
and rerun the checks. Keep test assertions and coverage intact when fixing
failures. Record the result of each command on the final pass and concrete
evidence for every acceptance criterion.

Review the diff and stage your own changed paths explicitly. Commit only
those paths on the unit branch, with the trailer `Bulletfarm-Unit: <unit_id>`
on every commit. Keep prior attempts and other people's commits intact. Leave
integration to the integrator and publication to the integrate gate.

## Report the attempt

Write JSON matching `agents/implementer/receipt.schema.json` at the claimed
unit's `bf.receipt_dir/<iteration-bead-id>.json` outside the worktree. Include `receipt` =
`bulletfarm/implementer/v1`, `role` = `implementer`, `run_id` from
`bf.run_id`, `bead_id` of this step, `attempt` from `gc.attempt` (default 1),
`unit_id`, absolute `worktree`, `branch`, `status` and a short `summary`.

Use `done` when the unit meets all its criteria and all applicable profile
checks pass. Include:

- `commits` this unit made after `bf.base_commit`, oldest first, each with its
  full `sha` and `subject`, including those of its earlier attempts. The gate
  rejects a commit of a needed unit.
- `files` changed by those commits, with repository-relative `path` and
  `status` (`added`, `modified`, `deleted` or `renamed`). For a rename
  also give `old_path`. List every changed path outside the unit's surface
  in `outside_surface` with its `why`, or use an empty array.
- `commands`, each with its profile `name`, exact `command` and actual
  `exit_code`.
- `acceptance`, one entry per `criterion` copied exactly from
  `bf.unit_acceptance`, with `met`, specific `evidence` such as a test name
  or observed result, and what verified it: `commands`, the `name`s of the
  entries in your `commands` list that ran for it and passed, and `test_ids`,
  the tests among them that assert it. Name a final check of the profile
  (`final_checks.NAME`) when only that check can verify the criterion; the
  final gate runs it later. Use `commands: []` when no test or command covers
  the criterion. The gate rejects a name that is neither a command that passed
  in this receipt nor a final check of the profile.

If completing the unit needs a person's decision or a correction outside
your authority, use `blocked` with a specific `blocked_reason`. The gate
stops the step and sends it to a person. After writing either receipt,
close only the claimed step with
`bash "{{ .ConfigDir }}/lib/receipt.sh" finish CITY RIG implementer RECEIPT RUN BEAD ATTEMPT`.
The helper records an explicitly blocked attempt for the person handling the run. Its gate checks
the evidence and closes the unit bead after a pass.
{{- end }}
