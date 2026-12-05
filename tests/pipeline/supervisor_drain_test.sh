# Real supervisor + Claude Code verification for the parked drain-root workaround.
# This is intentionally opt-in: it starts a registered scratch city and spends
# model tokens. The local Git remote and all project work remain under /tmp.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_CLAUDE_LIVE:-0}" != 1 ]; then
  printf '  skipped supervised Claude drain (BF_TEST_CLAUDE_LIVE=1 to run)\n'
  t_done
fi
if ! command -v claude >/dev/null 2>&1 && [ -x "$HOME/.local/bin/claude" ]; then
  PATH="$HOME/.local/bin:$PATH"
  export PATH
fi
if ! command -v claude >/dev/null 2>&1; then
  T_COUNT=$((T_COUNT + 1))
  t_fail 'Claude Code executable is unavailable'
  t_done
fi
if ! claude auth status >/dev/null 2>&1; then
  T_COUNT=$((T_COUNT + 1))
  t_fail 'Claude Code is not authenticated; no live session was started'
  t_done
fi

t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"
export BULLETFARM_WORKTREE_BASE="$s/worktrees"
registered=0
cleanup() {
  gc stop "$city" >/dev/null 2>&1 || true
  [ "$registered" = 0 ] || gc unregister "$city" >/dev/null 2>&1 || true
  t_cleanup
}
trap cleanup EXIT
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture
git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/.bulletfarm"
printf 'Create src/report containing the exact text report-ready.\n' > "$rig/specs/report/source.md"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema=1
languages=[]
[surfaces]
source=["src/**"]
[commands]
test="test \"$(cat src/report)\" = report-ready"
PROFILE
git -C "$rig" add . && git -C "$rig" commit -qm A &&
  git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
"$T_ROOT/city/create.sh" --city "$city" --city-name supervised --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"
rig_before="$(git -C "$rig" status --porcelain --untracked-files=all)"
engine() { gc --city "$city" --rig fixture "$@"; }
. "$T_ROOT/lib/worktree.sh"
start="$(git -C "$rig" rev-parse refs/remotes/origin/main^{commit})"
run="$(engine bd create 'Supervised drain fixture' --type convoy --labels owned --metadata '{"bf.rig":"fixture","bf.flow":"full","bf.phase":"implementing","bf.start_commit":"'"$start"'","bf.target":"main"}' --silent)" || exit 1
run_tree="$(bf_worktree_run "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" main "$start")" || exit 1
cat > "$run_tree/specs/report/design.md" <<'DESIGN'
# Report fixture

The Backend Hand owns `src/report`. Write exactly `report-ready` and verify it
with the profile test. No other unit or role is needed.

```bulletfarm-plan
{"schema":2,"token_budget":4000,"not_needed":[],"units":[{"id":"report","role":"backend","tester":false,"title":"Write the report marker","surface":["src/report"],"acceptance":["src/report contains report-ready."],"needs":[]}]}
```
DESIGN
git -C "$run_tree" add specs/report/design.md && git -C "$run_tree" commit -qm 'Accept report fixture design' || exit 1
base="$(git -C "$run_tree" rev-parse HEAD)"
unit_tree="$(bf_worktree_unit "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" report)" || exit 1
receipts="$city/.gc/bulletfarm/receipts/$run"; mkdir -p "$receipts"
assignment="$run-unit-report"
metadata="$(jq -nc --arg run "$run" --arg tree "$unit_tree" --arg base "$base" --arg spec "$run_tree/specs/report" --arg receipts "$receipts" '{
  "bf.run_id":$run,"bf.unit_id":"report","bf.base_commit":$base,"bf.unit_paths":"[\"src/report\"]",
  "bf.worktree":$tree,"bf.branch":("bulletfarm/unit-"+$run+"/report"),"bf.spec_dir":$spec,
  "bf.receipt_dir":$receipts,"bf.tester":"false","bf.unit_acceptance":"[\"src/report contains report-ready.\"]",
  "bf.unit_needs":"[]","bf.implementation_role":"backend","bf.tier":"cheap","gc.work_dir":$tree
}')"
engine bd create 'Write the report marker' --id "$assignment" --metadata "$metadata" --silent >/dev/null || exit 1
convoy="$(engine convoy create "Crew for $run: backend, untested, 1" "$assignment" --json | jq -er .convoy_id)" || exit 1
engine bd update "$convoy" --set-metadata "bf.run_id=$run" >/dev/null || exit 1
gate="$(/bin/bash "$T_ROOT/lib/unit-gate.sh" install "$city" fixture "$rig" "$BULLETFARM_WORKTREE_BASE")" || exit 1
mv -f "$gate" "$gate-inner"
cat > "$gate" <<GATE
#!/bin/bash
printf '%s %s\n' "\$(date +%s)" "\${GC_BEAD_ID:-}" >> "$s/gate-times"
exec /bin/bash "$gate-inner" "\$@"
GATE
chmod 700 "$gate"
cooked="$(engine formula cook bulletfarm-crew --attach "$convoy" --var "parking=fixture/bulletfarm.unit-root" --var "implementer=fixture/bulletfarm.backend" --var "run_id=$run" --var "unit_gate=$gate" --json)" || exit 1
root="$(jq -er .root_id <<< "$cooked")" || exit 1
gc start "$city" > "$s/start.log" 2>&1 || { cat "$s/start.log"; exit 1; }
registered=1

# Observe the root throughout execution. A real worker claiming it is a failure
# even if a later retry happens to make the final outcome pass.
: > "$s/root-states"
iteration=""; iteration_closed=""; outcome=""
while [ "$SECONDS" -lt 300 ]; do
  row="$(engine bd show "$root" --json 2>/dev/null)" || row=''
  [ -z "$row" ] || jq -r '.[0] | [.status,.metadata["gc.outcome"] // "",.assignee // ""] | @tsv' <<< "$row" >> "$s/root-states"
  outcome="$(jq -r '.[0].metadata["gc.outcome"] // empty' <<< "$row" 2>/dev/null)"
  if [ -z "$iteration" ]; then
    iteration="$(engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$root" --json 2>/dev/null | jq -r '[.[] | select(.metadata["gc.step_id"]=="implement" and .metadata["gc.kind"]=="ralph")][0].id // empty')"
  fi
  if [ -n "$iteration" ] && [ -z "$iteration_closed" ]; then
    status="$(engine bd show "$iteration" --json 2>/dev/null | jq -r '.[0].status // empty')"
    if [ "$status" = closed ]; then iteration_closed="$(date +%s)"; fi
  fi
  [ "$outcome" != pass ] && [ "$outcome" != fail ] || break
  sleep 1
done
printf 'root=%s\niteration=%s\noutcome=%s\niteration_closed=%s\n' "$run" "$iteration" "$outcome" "$iteration_closed" > "$s/observations"
t_eq 'real supervisor completes the drain without stalling' pass "$outcome"
t_eq 'parked workflow root was never claimed' 0 "$(awk '$1=="in_progress" || $3!=""{n++} END{print n+0}' "$s/root-states")"
t_eq 'unit gate ran' 1 "$(wc -l < "$s/gate-times" 2>/dev/null | tr -d ' ')"
if [ -s "$s/gate-times" ] && [ -n "$iteration_closed" ]; then
  gate_time="$(head -n 1 "$s/gate-times" | cut -d' ' -f1)"
  delay=$((gate_time-iteration_closed))
else
  delay=9999
fi
printf 'gate_delay_seconds=%s\n' "$delay" >> "$s/observations"
t_eq 'supervisor did not reproduce the ten-minute late gate' yes "$([ "$delay" -le 120 ] && echo yes || echo no)"
t_eq 'unit passed its real gate' closed "$(engine bd show "$assignment" --json | jq -r '.[0].status')"
sessions="$(engine session list --state all --json)"
t_eq 'suspended imported parking target never started' 0 "$(jq '[.sessions[] | select(.template|test("bulletfarm.unit-root"))] | length' <<< "$sessions")"
session="$(engine bd show "$iteration" --json 2>/dev/null | jq -r '.[0].metadata["gc.session_id"] // .[0].assignee // empty')"
t_eq 'Claude session claimed the unit step' yes "$([ -n "$session" ] && jq -e --arg id "$session" '.sessions[] | select(.id==$id and .provider=="claude")' <<< "$sessions" >/dev/null && echo yes || echo no)"
t_eq 'rig checkout stayed untouched' "$rig_before" "$(git -C "$rig" status --porcelain --untracked-files=all)"
cat "$s/observations"
t_done
