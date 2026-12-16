# Compile the actual pack formulas with gc's v2 graph compiler. Only selected
# lanes may receive work, and publication must wait for the triage check.
. "$(dirname "$0")/../helpers.sh"
t_scratch
if ! command -v gc >/dev/null 2>&1 || [ "${BF_TEST_GC:-1}" = 0 ]; then t_done; fi
git init -q "$T_SCRATCH/rig"
"$T_ROOT/city/create.sh" --render-only --city "$T_SCRATCH/city" --rig-name demo --rig-path "$T_SCRATCH/rig" >/dev/null || exit 1
show() { gc --city "$T_SCRATCH/city" --rig demo formula show "$@" --json; }
show bulletfarm-review-lanes --var select_docs=true --var select_tests=true > "$T_SCRATCH/compiled" || exit 1
t_status "two planned lanes materialized, with separate checks" 0 jq -e \
  '[.steps[]|select(.id|endswith(".iteration.1"))|.metadata["bf.lane"]]|sort==["docs","tests"]' "$T_SCRATCH/compiled"
t_status "each lane checks its receipt" 0 jq -e \
  '[.steps[]|select(.metadata["gc.kind"]=="ralph")|.metadata["bf.lane"]]|sort==["docs","tests"]' "$T_SCRATCH/compiled"
show bulletfarm-review-lanes --var select_security=true --var reviewer=demo/bulletfarm.reviewer-strong --var security_reviewer=demo/bulletfarm.reviewer-security-strong > "$T_SCRATCH/one" || exit 1
t_status "one requested lane produces one reviewer" 0 jq -e \
  '[.steps[]|select(.id|endswith(".iteration.1"))|.metadata["bf.lane"]]==["security"]' "$T_SCRATCH/one"
t_eq "security uses its dedicated independent pool variable" '{{security_reviewer}}' \
  "$(jq -r '.steps[]|select(.id|endswith(".security.iteration.1"))|.metadata["gc.run_target"]' "$T_SCRATCH/one")"
t_eq "security retains triage's selected risk tier variable" '{{tier}}' \
  "$(jq -r '.steps[]|select(.id|endswith(".security.iteration.1"))|.metadata["bf.tier"]' "$T_SCRATCH/one")"
show bulletfarm-review > "$T_SCRATCH/parent" || exit 1
t_status "root has triage, independent verification and publication controls" 0 jq -e \
  '[.steps[]|select(.metadata["gc.kind"]=="ralph")|.metadata["bf.review_phase"]]|sort==["final","publish","triage"]' "$T_SCRATCH/parent"
# A step that fails ends its workflow: gc's abort_scope skips the other steps.
for file in parent compiled; do
  t_status "$file: every reviewed step aborts the scope when it fails" 0 jq -e \
    '([.steps[]|select(.metadata["gc.kind"]=="scope")|.id|split(".")[-1]]) as $body | ($body|length)==1 and
     all(.steps[]|select(.metadata["gc.kind"]=="ralph"); .metadata["gc.on_fail"]=="abort_scope" and .metadata["gc.scope_ref"]==$body[0])' "$T_SCRATCH/$file"
done
t_done
