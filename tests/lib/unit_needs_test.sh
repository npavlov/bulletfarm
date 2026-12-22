# Contract: a unit starts from the verified code of every unit it needs. The
# gate of the last of them merges their heads into the unit's branch and moves
# its base commit there, so the unit's own changes stay apart, then closes the
# marker that holds the unit's agent. Two needed units that conflict stop the
# unit for a person, with the paths named.
. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/units.sh"

work left src/left.txt left && verified left bf.tested_head
t_status 'the first of two needed units passes' 0 pass left
t_eq 'the unit still waits' "open/$start" "$(status demo-ready-total)/$(meta demo-total bf.base_commit)"
work right src/right.txt right && verified right bf.hand_head
t_status 'the gate prepares the unit, then is cut off' 0 release right
t_eq 'its marker is closed' closed "$(status demo-ready-total)"
# The agent's next attempt changed the unit that had not passed yet.
work right src/right.txt 'right again' && verified right bf.hand_head
t_status 'the second needed unit passes' 0 pass right
t_eq 'the unit may start' closed "$(status demo-ready-total)"
t_eq 'with the verified code of both' 'left right again' "$(cat "$(tree total)/src/left.txt" "$(tree total)/src/right.txt" | paste -sd ' ' -)"
t_eq 'its base is that revision' "$(tip total)" "$(meta demo-total bf.base_commit)"
t_status 'which contains the first head' 0 git -C "$rig" merge-base --is-ancestor "$(tip left)" "$(tip total)"
t_status 'and the second' 0 git -C "$rig" merge-base --is-ancestor "$(tip right)" "$(tip total)"

work total src/total.txt total && verified total bf.hand_head
t_eq "only the unit's own path counts as its change" src/total.txt \
  "$(git -C "$rig" diff --name-only "$(meta demo-total bf.base_commit)" "$(tip total)")"
prepared="$(meta demo-total bf.base_commit)"
t_status 'a repeated gate of a needed unit' 0 release right
t_eq 'leaves a unit that started alone' "$prepared" "$(meta demo-total bf.base_commit)"
t_eq 'the next unit in the chain waited' open "$(status demo-ready-page)"
t_status 'the middle of the chain passes' 0 pass total
t_eq 'the end of the chain starts from its head' "$(tip total)" "$(meta demo-page bf.base_commit)"
t_eq 'and holds the whole chain' 'left right again total' \
  "$(cat "$(tree page)/src/left.txt" "$(tree page)/src/right.txt" "$(tree page)/src/total.txt" | paste -sd ' ' -)"

# --- Two needed units that changed the same path.
rm -rf "${T_SCRATCH:?}"/rig "$T_SCRATCH"/city "$T_SCRATCH"/trees "$T_SCRATCH"/receipts
. "$T_ROOT/tests/fixtures/pipeline/units.sh"
work left src/shared.txt left && verified left bf.tested_head && pass left || exit 1
work right src/shared.txt right && verified right bf.hand_head
t_status 'the needed unit passes all the same' 0 pass right
t_contains 'the gate names the path' src/shared.txt "$T_OUT"
t_eq 'the dependent does not start' open "$(status demo-ready-total)"
t_eq 'it is the unit that stopped' failed/skipped/blocked/total \
  "$(meta demo-total bf.phase)/$(meta demo-page bf.phase)/$(meta demo-run bf.phase)/$(meta demo-run bf.blocked_unit)"
reason="$(meta demo-run bf.blocked_reason)"
t_contains 'the run names the units' '(left, right)' "$reason"
t_contains 'the path' 'conflicting changes in src/shared.txt' "$reason"
t_contains 'and where to resolve it' "$(tree total)" "$reason"
t_done
