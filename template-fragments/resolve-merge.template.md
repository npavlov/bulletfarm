{{ define "bulletfarm-resolve-merge" -}}
If the step has `bf.action=resolve_merge`, follow this assignment instead of
the regular role handoff below. The run was published at `bf.published` and
its target branch commit `bf.merge_target` is being merged into it in
`bf.worktree`:

- A merge in progress has conflicting paths. Resolve them so that both sides
  keep their intended behavior, then commit the merge.
- A merge already committed failed the project's checks, or its gate. Repair
  what the merge broke, in a new commit.

Read the spec, the rules and both sides of each conflict first. Change only
what the merge needs. Keep the spec, `design.md`, the project profile and the
tests' expectations as the merge leaves them, keep both commits in the
branch's history, and never rebase, amend published commits or push. Run the
profile checks on the result and leave the worktree clean. The committed merge
is the result, so write no receipt for it; close only the claimed step with
`bash "{{ .ConfigDir }}/lib/budget-finish.sh" CITY RIG RUN BEAD pipeline`.
The gate then checks the revision and publishes it.

If the two sides need a product decision, leave the merge as it is and write
your role's blocked receipt, with the conflicting paths and the decision
needed in `blocked_reason`. Finish with the `receipt.sh finish` command at the
end of this prompt; the step then waits for a person.
{{- end }}
