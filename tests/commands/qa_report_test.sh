# A completed QA report must bind observed interactions to every passed or
# failed criterion even when a structurally valid JSON receipt is supplied.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/rig"
git init -q "$T_SCRATCH/rig"
echo fixture > "$T_SCRATCH/rig/feature"
git -C "$T_SCRATCH/rig" add feature && git -C "$T_SCRATCH/rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm Fixture || exit 1
sha="$(git -C "$T_SCRATCH/rig" rev-parse HEAD)"
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$T_SCRATCH/checker"
  cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ] || exit 1
if jq -e '.status=="blocked"' "$3" >/dev/null; then exit 3; fi
FAKE
  chmod +x "$BULLETFARM_CC_BIN"
fi
echo '{"criteria":["Shows the saved value."],"testerScenarios":[]}' > "$T_SCRATCH/criteria.json"
digest="$(shasum -a 256 "$T_SCRATCH/criteria.json" | cut -d' ' -f1)"
echo '{"id":"1234567890abcdef12345678","method":"GET","path":"/item","status":200}' > "$T_SCRATCH/interactions.jsonl"
jq -n --arg head "$sha" '{receipt:"bulletfarm/manual-qa/v1",role:"manual-qa",source_run_id:"demo-source",run_id:"demo-qa",bead_id:"demo-step",attempt:1,head_sha:$head,status:"done",summary:"Observed all criteria.",criteria:[{criterion:"Shows the saved value.",result:"fail",action:"GET /item",evidence:"The service returned an empty response.",interaction_ids:["1234567890abcdef12345678"]}]}' > "$T_SCRATCH/report"
check() {
  ruby -r "$T_ROOT/commands/qa/qa.rb" -e '
    root, dir, sha, digest = ARGV
    flow = ManualQA.new(dir, "demo", root, dir, "demo-source")
    flow.check_report(File.join(dir, "input"), {}, {"bf.qa_tree"=>root, "bf.qa_head"=>sha,"bf.qa_expected"=>digest}, dir, "demo-qa", "demo-step")
  ' "$T_SCRATCH/rig" "$T_SCRATCH" "$sha" "$digest"
}
input() { jq "$1" "$T_SCRATCH/report" > "$T_SCRATCH/input"; }
input '.'
t_status 'observed failing criterion completes QA' 0 check
input '.criteria[0].interaction_ids=[]'
t_status 'unobserved failure rejected' 1 check
input '.criteria[0].interaction_ids=["fff"]'
t_status 'invented interaction rejected' 1 check
input '.criteria[0].criterion="Different scenario"'
t_status 'missing original criterion rejected' 1 check
input '.criteria[0].result="untested" | del(.criteria[0].interaction_ids)'
t_status 'unsupported scenario may be untested with an explanation' 0 check
input '.head_sha="aa"'
t_status 'stale report rejected' 1 check
input '.'
printf 'edited' >> "$T_SCRATCH/rig/feature"
t_status 'changed tracked code rejected' 1 check
t_done
