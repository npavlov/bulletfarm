Show the clarifying questions the Architect (full flow) or Solo (direct flow)
asked before the design or the code, with the proposed defaults and any answers.

    bulletfarm [--city DIR] [--rig NAME] questions RUN [--json]

`state` is `none` (no questions, or the step was skipped), `waiting` (the run
holds until `bulletfarm answer`) or `answered`. The same text is committed as
`questions.md` in the spec folder.

With --json also: `answers_revision` and `corrections`, what the operator
changed since; `original_answer` of a corrected question; `spec_changes`, the
spec files changed with the answers; `can_correct`, whether `correct` takes a
correction now, else `cannot_correct_reason`; and `spec_files`, the files
`answer --spec` or `correct --spec` can change now, with their text.
