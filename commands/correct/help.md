Correct what a run's design starts from, before that design is accepted: an
answer given earlier, a fact the Architect needs, or the spec itself.

    bulletfarm [--city DIR] [--rig NAME] correct RUN [--answer ID=TEXT ...] [--note TEXT] [--spec PATH=FILE ...] [--json]

`--answer` replaces an answer the run was already released with. `--note` adds
a fact, also when the run asked no questions. `--spec` replaces a file of the
run's spec folder with the text in FILE; PATH is relative to that folder, and
`questions RUN --json` lists the files. The target branch stays as it is.

The correction is committed on the run branch, in `questions.md` next to the
original answer. What happens then depends on where the run is (full flow):

- The Architect is writing the design: the design is refused until it follows
  the correction, so no review is spent on the outdated one.
- The design is in review: the review finishes, and its findings go back to the
  Architect together with the correction, for one new revision and one more
  review.
- The design waits for your approval: it goes back to the Architect, as with
  `send-back`.

Once the design is accepted, and in a direct run while Solo works, a correction
is refused: use `rework RUN --note TEXT` when the draft is published. A direct
run that stopped, for example because an answer contradicts the spec, takes a
correction; continue it with `resume RUN`.

To answer questions the run still waits for, use `answer`.
