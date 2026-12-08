Show the clarifying questions the Architect (full flow) or Solo (direct flow)
asked before the design or the code, with the proposed defaults and any answers.

    bulletfarm [--city DIR] [--rig NAME] questions RUN [--json]

`state` is `none` (no questions, or the step was skipped), `waiting` (the run
holds until `bulletfarm answer`) or `answered`. The same text is committed as
`questions.md` in the spec folder.
