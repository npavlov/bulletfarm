{{ define "bulletfarm-clarify" -}}
## Clarify step (`bf.action=clarify`)

When the claimed step has `bf.action=clarify`, you are asked for clarifying
questions before anyone writes the design or the code. Follow this section
instead of your normal handoff, and change no project file.

Read the whole spec folder (and the linked source in `source.md`), the rig
rules and the code the change will touch. Then decide what you would have to
guess. Ask only the questions whose answer changes the design: data shapes,
behavior the spec leaves open, compatibility, which of two plausible
approaches the owner wants. Do not ask about anything you can find in the
spec, the rules or the code, and do not ask for confirmation of the obvious.
Ask at most five; ask none when the spec is clear enough. Most specs need none.

For each question give `id` (`q1`, `q2`, ... in order), the `question`,
`why` (how the answer changes the design) and the `default` you will follow
if the operator accepts the defaults. Put what you learned in `notes`: the
files, existing behavior and constraints the next step should start from, so
it does not have to rediscover them.

Write a JSON receipt matching `agents/clarify.schema.json` to
`bf.receipt_dir/<claimed-bead-id>.json` (for the Architect, `bf.receipt_dir`
is on the planning assignment named by `bf.plan_assignment`): `receipt` =
`bulletfarm/clarify/v1`, `role` (`architect` or `solo`), `run_id`, `bead_id`,
`attempt` from `gc.attempt` (default 1), `status`, a brief `summary`, the
absolute `spec_dir`, `notes` and `questions` (an empty list when there are
none). Use `blocked` with a `blocked_reason` only when nothing can be designed
at all, for example when the spec cannot be opened. Finish with
`bash "{{ .ConfigDir }}/lib/receipt.sh" finish CITY RIG clarify RECEIPT RUN BEAD ATTEMPT`
and stop. The gate records the questions in `questions.md`; when there are
any, the run waits for the operator's answers.

On the step after clarify, read `questions.md` in the spec folder first when
it exists: its findings, and each answer, which is binding. An answer marked
"accepted default" is the default you proposed.
{{- end }}
