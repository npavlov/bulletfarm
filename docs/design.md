# The architect's design

For a full-flow run, the architect writes `design.md` in the assigned spec
folder in the run worktree. A linked spec keeps `source.md` in that folder.
Read the spec and its linked material, scoped instructions, confirmed rig
profile and relevant code before writing the design. On a send-back, use the
person's note to replace the same file. The approved design travels with
the feature on the run branch.

Start with a technical design a Hand can implement directly. Describe what
changes and why, components and files, interface and data shapes, failure
and compatibility cases, acceptance criteria and how to verify them. Record
unresolved questions for the operator. Explain why the proposed units can
be delivered independently or why a dependency is necessary.

## Final work plan

End the document with exactly one fenced JSON block tagged
`bulletfarm-plan`. The opening and closing fences start at the beginning
of their lines. Leave only whitespace after the closing fence.

```bulletfarm-plan
{
  "schema": 1,
  "crew": 2,
  "token_budget": 24000,
  "not_needed": [
    {"work": "Storage migration", "reason": "The export reads the existing format."}
  ],
  "units": [
    {
      "id": "encoder",
      "title": "Encode a record in the export format",
      "surface": ["export/encoder", "tests/export/encoder"],
      "acceptance": ["An empty field survives the export round trip."],
      "needs": []
    },
    {
      "id": "download",
      "title": "Expose the export through the existing download command",
      "surface": ["commands/download/**", "tests/download/new-export"],
      "acceptance": ["Downloading two records emits both in input order."],
      "needs": ["encoder"]
    }
  ]
}
```

`crew` is the number of Hands, one per unit. Set it to 1 for one Hand
implementing the whole design. It must fit the configured cap for the run.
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

Run the checker with the maximum Hand count configured for this run:

```bash
bash lib/plan.sh json CITY RIG_NAME WORKTREE SPEC_DIR MAX_HANDS
bash lib/plan.sh files CITY RIG_NAME WORKTREE SPEC_DIR MAX_HANDS
```

Both forms validate the design against the confirmed profile in that
worktree. `SPEC_DIR` may be absolute or relative to the worktree. On
success, `json` returns the plan object in authored unit order and `files`
returns a map from each unit ID to its sorted writable file paths. Save
that ownership at dispatch so later work cannot change another unit's
assignment. A refused plan prints its reason on stderr.
