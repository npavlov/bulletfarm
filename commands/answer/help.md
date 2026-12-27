Answer the clarifying questions a run is waiting on, and release it.

    bulletfarm [--city DIR] [--rig NAME] answer RUN --answer ID=TEXT [--answer ID=TEXT ...] [--defaults] [--spec PATH=FILE ...] [--json]
    bulletfarm [--city DIR] [--rig NAME] answer RUN --defaults [--spec PATH=FILE ...] [--json]

Every question needs an answer. With --defaults, each question you leave out
takes the default the agent proposed. Answers are recorded in questions.md in
the spec folder, committed on the run branch, and are binding on the next step.
See the questions with `bulletfarm questions RUN`.

When an answer changes what the spec asks for, change the spec in the same
command: `--spec PATH=FILE` replaces a file of the run's spec folder with the
text in FILE. PATH is relative to that folder and names a file it already has;
`questions RUN --json` lists them. questions.md and design.md belong to the
pipeline. For a linked spec, write the changed criterion below the link in
source.md. The change is committed with the answers on the run branch, so the
code, the tests and the final gate use it; the target branch gets it with the
feature.

After the run was released, `correct` changes an answer.
