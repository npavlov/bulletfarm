Answer the clarifying questions a run is waiting on, and release it.

    bulletfarm [--city DIR] [--rig NAME] answer RUN --answer ID=TEXT [--answer ID=TEXT ...] [--defaults] [--json]
    bulletfarm [--city DIR] [--rig NAME] answer RUN --defaults [--json]

Every question needs an answer. With --defaults, each question you leave out
takes the default the agent proposed. Answers are recorded in questions.md in
the spec folder, committed with the design, and are binding on the next step.
See the questions with `bulletfarm questions RUN`.
