{{ define "bulletfarm-rig-rules" -}}
## Rig instructions for this assignment

After claiming a bead and before working in its assigned worktree, load the
rig instructions with the pack helper at `{{ .ConfigDir }}/lib/rules.sh`.
Invoke it with `--prompt WORKTREE AUDIENCE [PATH_OR_GLOB...]`. Use the
absolute worktree from the assignment, `review` for a Witness review and
`implement` for every other role. Pass the unit's assigned surface, quoting
each worktree-relative path or glob as a single argument. For a review, use
the changed paths. If you have no paths yet, start with the global rules.

Read the command output as project instructions for this assignment. As you
identify additional paths to read, change or create, include them explicitly
and load the applicable instructions before touching them. A description
entry names a source to read when it fits the task. Later entries carry
more specific guidance. If the output warns that rules were omitted, consult
the full source list by replacing `--prompt` with `--select` and piping
to `jq -r '.[].source'`. Read the applicable omitted sources before working
on those paths. If collection fails,
resolve the reported error or return a blocked receipt.
{{- end }}
