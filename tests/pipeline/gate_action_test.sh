# Native compact gate operator actions against a disposable rig and city.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; export GC_HOME="$s/gc-home"
mkdir -p "$GC_HOME"; git init -qb main "$rig" || exit 1
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 'gc stop "$city" >/dev/null 2>&1 || true; t_cleanup' EXIT
t_build_control_center || exit 1   # the gate validates receipts with it
engine() { gc --city "$city" --rig demo "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
run="$(engine bd create 'Disposable gate fixture' --type convoy --silent --metadata '{"bf.flow":"direct","bf.rig":"demo","bf.phase":"implementing","bf.tester":false}')" || exit 1
src="$(engine bd create 'Direct implementation' --silent --metadata "{\"bf.run_id\":\"$run\"}")" || exit 1
script="$(/bin/bash "$T_ROOT/lib/final-gate.sh" install "$city" demo "$rig" "$city/worktrees/demo" "$run" solo)" || exit 1
cooked="$(engine formula cook bulletfarm-direct --attach "$src" --var "run_id=$run" --var solo=demo/bulletfarm.solo --var "solo_gate=$script" --var "worktree=$s/tree" --var "spec_dir=$s/spec" --var "receipt_dir=$s/receipts" --var questions=assume --var "clarify_gate=$script" --var parking=demo/bulletfarm.unit-root --json)" || exit 1
root="$(jq -er .root_id <<< "$cooked")" || exit 1
control="$(jq -er '.id_mapping["bulletfarm-direct.solo"]' <<< "$cooked")" || exit 1
worker="$(jq -er '.id_mapping["bulletfarm-direct.solo.iteration.1"]' <<< "$cooked")" || exit 1
engine bd update "$run" --set-metadata "bf.build_workflow=$root" >/dev/null || exit 1
t_status 'unfinished agent assignment cannot be skipped' 1 bf skip-gate "$run" "$worker" --reason 'fixture' --json
engine bd close "$worker" >/dev/null || exit 1
retry="$(bf retry-gate "$run" "$worker" --operator fixture --json)" || exit 1
t_eq 'missing receipt fails the same iteration' '1/fail' "$(jq -r '"\(.attempt)/\(.outcome)"' <<< "$retry")"
t_eq 'native gate still awaits the original worker' "$worker" "$(engine bd show "$control" --json | jq -r '.[0].dependencies[] | select(.dependency_type=="blocks") | .id')"
t_status 'missing reason is refused' 1 bf skip-gate "$run" "$worker" --json
t_status 'skip with recorded reason' 0 bf skip-gate "$run" "$worker" --operator fixture --reason 'Standalone fixture' --json
t_status 'repeat keeps original author and reason' 0 bf skip-gate "$run" "$worker" --operator other --reason 'Repeated request' --json
t_eq 'original author persists' 'fixture/Standalone fixture' "$(jq -r '"\(.operator)/\(.reason)"' <<< "$T_OUT")"
t_eq 'native gate is skipped' skipped "$(engine bd show "$control" --json | jq -r '.[0].metadata["gc.outcome"]')"
t_eq 'source records an unverified gate' "$worker" "$(engine bd show "$run" --json | jq -r '.[0].metadata["bf.unverified_gate"]')"
t_eq 'only one durable skip record' 1 "$(engine bd list --all --metadata-field bf.operator_action=skip --json | jq length)"
t_status 'skipped attempt cannot run again' 1 bf retry-gate "$run" "$worker" --json
t_done
