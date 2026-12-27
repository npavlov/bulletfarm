# Contract: aborting a rework ends that round only. The run is finished again
# at its published revision, exactly as the rework found it, says which round
# was aborted, keeps the round's work on a branch and accepts another rework.
# gc is the fixture fake; the project is invented.
. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/rework-setup.sh"
export GIT_CONFIG_GLOBAL="$T_SCRATCH/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Fixture && git config --global user.email fixture@example.invalid
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"; }
run() { jq -cS '."demo-run" | {status, metadata: (.metadata | with_entries(select(.value != null)))}' "$BF_FIXTURE_DB"; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
published() { # FLOW — the run as its first publication left it
  reset_source "$1"
  patch --arg start "$sha" --arg head "$sha" '."demo-run".metadata += {"bf.start_commit": $start, "bf.implementation_base": $start,
    "bf.build_workflow": "demo-old", "bf.verified_head": $head, "bf.verification": ({head: $head, commands: []} | tojson)}'
}
# The fake cooks bare workflow roots; gc's say what they are.
cooked() { patch 'map_values(if .metadata["gc.formula_name"] then .status //= "open" | .metadata["gc.kind"] = "workflow" else . end)'; }
# What only an aborted round adds.
notes='del(.metadata["bf.round_aborted"], .metadata["bf.aborted_reworks"], .metadata["bf.last_plan_generation"])'
tree="$base/demo-run/run"

published full
before="$(run | jq -cS .)"
t_status 'a published run has nothing to abort' 1 bf abort demo-run
t_contains 'and says so' 'run already finished' "$T_OUT"
t_status 'rework' 0 bf rework demo-run --note 'Explain the value' --json
cooked
# The Architect and the gates were at work when the operator changed their mind.
echo 'New design' >> "$tree/specs/demo/design.md"
git -C "$tree" commit -qam 'Accept design for demo-run' || exit 1
echo half > "$tree/half-done"
patch '."demo-run".metadata += {"bf.design_sha256": "other", "bf.design_commit": "other", "bf.phase": "blocked", "bf.blocked_unit": "io",
  "bf.unverified_gate": "skipped-gate", "bf.verification": "{\"head\":\"unpublished\"}"}'
t_status 'abort the rework' 0 bf abort demo-run --json
result="$T_OUT"
t_eq 'the result names the round and the revision' "rework 1/$sha" "$(jq -r '"\(.abortedRound)/\(.publishedHead)"' <<< "$result")"
t_eq 'the run is what the rework found' "$before" "$(run | jq -cS "$notes")"
t_eq 'and notes the aborted round' 'rework 1' "$(meta demo-run bf.round_aborted)"
t_eq 'its planning is over' canceled "$(meta demo-run-plan-2-workflow gc.outcome)"
branch="$(jq -r '.savedBranches[0]' <<< "$result")"
t_eq 'the unfinished work is on a branch' bulletfarm/aborted/demo-run/rework-1/run "$branch"
t_eq 'with uncommitted files' half "$(git -C "$rig" show "$branch:half-done")"
t_contains 'and the new design' 'New design' "$(git -C "$rig" show "$branch:specs/demo/design.md")"
t_eq 'the checkout stays, at the published revision' "$sha/" "$(git -C "$tree" rev-parse HEAD)/$(git -C "$tree" status --porcelain)"
t_eq 'nothing is reported as retained' 0 "$(jq '.retainedWorktrees | length' <<< "$result")"
t_status 'aborting twice' 1 bf abort demo-run

t_status 'another rework starts' 0 bf rework demo-run --note 'Explain it better' --json
cooked
t_eq 'as a new round with a new design revision' 2/3 "$(meta demo-run bf.rework_generation)/$(meta demo-run bf.plan_generation)"
t_eq 'on its own assignment' 'Explain it better' "$(meta demo-run-plan-3 bf.replan_note)"
t_eq 'the note of the aborted one is gone' '' "$(meta demo-run bf.round_aborted)"
t_status 'and can be aborted too' 0 bf abort demo-run
t_contains 'in words' "Aborted rework 2 of run demo-run. The run is finished again at its published revision ${sha:0:12}." "$T_OUT"
t_eq 'back to the same run' "$before" "$(run | jq -cS "$notes")"
t_eq 'both rounds are remembered' '[1,2]' "$(meta demo-run bf.aborted_reworks)"

# One agent with a changed criterion: neither outlives the aborted round.
published full
patch '."demo-run".metadata["bf.verification"] |= (fromjson | .criteria = [{criterion: "Read a value", unit: "io", state: "verified"}] | tojson)'
before="$(run | jq -cS .)"
t_status 'light rework with a changed criterion' 0 bf rework demo-run --note 'Read both' --light --criterion 'Read a value' --becomes 'Read two values' --json
cooked
t_eq 'the change is on the run branch' "$(meta demo-run bf.criteria_commit)" "$(git -C "$tree" rev-parse HEAD)"
t_status 'abort the light rework' 0 bf abort demo-run --json
t_eq 'the criterion and the full round are back' "$before" "$(run | jq -cS "$notes")"
t_status 'the published revision has no record of the change' 1 test -e "$tree/specs/demo/criteria-changes.md"

# Units: an aborted unit's checkout must not stop the next round.
published full
t_status 'rework one unit' 0 bf rework demo-run --note 'Fix input' --unit io --json
cooked
unit="$base/demo-run/units/io"
echo wrong > "$unit/wrong" && git -C "$unit" add . && git -C "$unit" commit -qm Wrong || exit 1
echo unsaved > "$unit/unsaved"
t_status 'abort it' 0 bf abort demo-run --json
t_eq 'the unit work is kept' unsaved "$(git -C "$rig" show bulletfarm/aborted/demo-run/rework-1/unit-io:unsaved)"
t_eq 'the unit bead is canceled' closed/canceled "$(jq -r '."demo-run-rw-1-unit-io" | "\(.status)/\(.metadata["gc.outcome"])"' "$BF_FIXTURE_DB")"
t_status 'the unit can be reworked again' 0 bf rework demo-run --note 'Fix input again' --unit io --json
t_eq 'from the published revision' "$sha" "$(git -C "$unit" rev-parse HEAD)"

published direct
before="$(run | jq -cS .)"
t_status 'direct rework' 0 bf rework demo-run --note 'Fix it' --json
cooked
t_status 'aborted' 0 bf abort demo-run --json
t_eq 'is finished again' "$before" "$(run | jq -cS "$notes")"
t_status 'and reworked again' 0 bf rework demo-run --note 'Fix it now' --json
t_eq 'by a fresh Solo assignment' demo-run "$(meta demo-run-direct-rw-2 bf.run_id)"

# An older pack recorded less of the run and left it aborted.
published full
before="$(run | jq -cS .)"
t_status 'rework of an older pack' 0 bf rework demo-run --note 'Explain' --json
patch '."demo-run".status = "closed" | ."demo-run".metadata += {"bf.phase": "aborted", "bf.abort_requested": "true", "bf.abort_finished": "true", "gc.outcome": "canceled"}
  | ."demo-run-rework-1".metadata |= del(.["bf.previous_state"], .["bf.previous_verification"])'
t_status 'aborting again repairs it' 0 bf abort demo-run --json
t_eq 'to the finished run' "$before" "$(run | jq -cS "$notes")"

t_status 'an aborted round is not evidence' 0 ruby --disable-gems - "$T_ROOT" <<'RUBY'
require File.join(ARGV.fetch(0), 'lib/run-round')
run = {'bf.aborted_reworks' => '[1]', 'bf.rework_generation' => '2'}
raise 'aborted round kept' unless RunRound.discarded?({'bf.rework_generation' => '1'}, run)
raise 'published round dropped' if RunRound.discarded?({'bf.rework_generation' => '2'}, run) || RunRound.discarded?({}, run)
raise 'first publication dropped' if RunRound.discarded?({}, {})
RUBY
t_done
