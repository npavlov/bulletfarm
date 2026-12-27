# Contract: what the setup scout is told about checks that cannot work or do
# harm (bf-1rk.3.37). A trial proposed a test command that skipped its database
# tests in silence, a prerequisite no worktree has, an image build under a fixed
# local name, and a command narrowed around a test that already failed.
. "$(dirname "$0")/../helpers.sh"
prompt="$(tr '\n' ' ' < "$T_ROOT/agents/scout/prompt.template.md" | tr -s ' ')"
t_contains "skipped tests are named" "Name in the summary the tests the command skips in a fresh worktree and the project's setting that forbids skipping" "$prompt"
t_contains "and run where nothing may be skipped" "Propose the full run as a final check with that setting in its command" "$prompt"
t_contains "a prerequisite no worktree has is not proposed" "needs an ignored file such as \`.env\`, or a variable a person exports, never passes there: do not propose it" "$prompt"
t_contains "shared local names are left alone" "Avoid a command that replaces something outside the worktree under a fixed name" "$prompt"
t_contains "a failing test is reported first" "When a check fails on the unchanged commit, report that before anything else in the summary" "$prompt"
t_contains "and not stepped around" "Never narrow a command so that it passes over a failing test" "$prompt"
t_contains "steps that pass stay when a joined one cannot" "keep the others and leave out only that one, by name" "$prompt"
t_contains "a prerequisite covers all the command uses" "\`requires\` must test everything the command uses" "$prompt"
t_done
