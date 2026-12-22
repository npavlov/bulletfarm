# Contract, compiled by gc itself: a step that fails starts nothing after it.
# gc releases a step when its blocker closes, whatever the outcome, so in every
# formula whose agent steps follow one another they share a scope that aborts.
. "$(dirname "$0")/../helpers.sh"
t_scratch
if ! command -v gc >/dev/null 2>&1 || [ "${BF_TEST_GC:-1}" = 0 ]; then t_done; fi
git init -q "$T_SCRATCH/rig"
"$T_ROOT/city/create.sh" --render-only --city "$T_SCRATCH/city" --rig-name demo --rig-path "$T_SCRATCH/rig" >/dev/null 2>&1 ||
  "$T_ROOT/city/create.sh" --allow-temporary --render-only --city "$T_SCRATCH/city" --rig-name demo --rig-path "$T_SCRATCH/rig" >/dev/null || exit 1
show() { gc --city "$T_SCRATCH/city" --rig demo formula show "$@" --json 2>/dev/null; }
for formula in "$T_ROOT"/formulas/*.toml; do
  name="$(basename "$formula" .toml)"
  vars=(); [ "$name" != bulletfarm-review-lanes ] || vars=(--var select_docs=true --var select_tests=true)
  case "$name" in bulletfarm-plan) vars=(--var questions=ask) ;;
    bulletfarm-direct*) vars=(--var questions=ask --var handoff=yes) ;;
    bulletfarm-unit-resume) vars=(--var start=implement --var tested=yes) ;; esac
  show "$name" ${vars[@]+"${vars[@]}"} > "$T_SCRATCH/compiled" || { t_status "$name compiles" 0 false; continue; }
  # The old drain formulas hold their integrator by the drain's own outcome.
  case "$name" in bulletfarm-build*) ;; *)
    t_status "$name: checked steps in sequence abort together" 0 jq -e '
      [.steps[] | select(.metadata["gc.kind"]=="ralph")] as $checked
      | [.steps[] | select(.metadata["gc.kind"]=="scope") | .metadata["gc.scope_name"]] as $scopes
      | if ($checked|length) < 2 and ($scopes|length) == 0 then true
        else ($scopes|length) == 1 and all($checked[]; .metadata["gc.on_fail"]=="abort_scope" and .metadata["gc.scope_ref"]==$scopes[0]) end' "$T_SCRATCH/compiled" ;;
  esac
  # A step without an outcome, as `bulletfarm answer` closes it, aborts nothing.
  t_status "$name: the answers step cannot abort" 0 jq -e 'all(.steps[] | select(.metadata["bf.action"]=="answers"); .metadata["gc.on_fail"]==null)' "$T_SCRATCH/compiled"
  case "$name" in bulletfarm-direct*)
    t_status "$name: a handoff holds Solo" 0 jq -e '[.steps[] | select(.id | endswith("handoff"))] | length == 1' "$T_SCRATCH/compiled"
    show "$name" --var questions=assume > "$T_SCRATCH/plain"
    t_status "$name: only a resume has one" 0 jq -e '(.steps | length) > 0 and all(.steps[]; .id | endswith("handoff") | not)' "$T_SCRATCH/plain" ;;
  esac
  # Five minutes were too few for the shortest check on a loaded machine.
  # lib/gate-retry.rb assumes these fifteen until it knows the step's own.
  t_status "$name: every check has at least fifteen minutes" 0 jq -e '
    all(.steps[] | select(.metadata["gc.kind"]=="ralph"); .metadata["gc.check_timeout"] | test("^(1[5-9]|[2-9][0-9])m$"))' "$T_SCRATCH/compiled"
done
t_done
