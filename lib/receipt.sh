# shellcheck shell=bash
# Validate a role's artifact offline, including the identity of its gc attempt.
BF_RECEIPT_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

. "$BF_RECEIPT_LIB/cc-binary.sh"

# bf_gate_store CITY RIG ARGS... — a bd command whose repetition changes
# nothing more. Inside a gate a short outage of the store is waited out
# (lib/gate-retry.rb).
bf_gate_store() {
  local city="$1" rig="$2"
  shift 2
  ruby --disable-gems "$BF_RECEIPT_LIB/gate-retry.rb" store "${GC_BIN:-gc}" --city "$city" --rig "$rig" bd "$@"
}

# bf_receipt_check ROLE FILE RUN BEAD ATTEMPT — 0 valid, 3 valid and blocked,
# 1 invalid, 2 no bulletfarm-cc to validate with (a configuration error, not
# retried as transient), 75 a transient failure.
bf_receipt_check() {
  [ "$#" -eq 5 ] || { echo 'expected ROLE FILE RUN BEAD ATTEMPT' >&2; return 75; }
  local role="$1" receipt="$2" run="$3" bead="$4" attempt="$5" rc=0 binary
  [[ "$role" =~ ^[a-z][a-z0-9-]*$ ]] || return 75
  binary="$(bf_cc_binary)" || { bf_cc_missing 'receipt validation'; return 2; }
  # The clarify step is shared by the architect and solo, so its schema is
  # shared too; every other role has its own.
  local schema="$BF_RECEIPT_LIB/../agents/$role/receipt.schema.json"
  [ "$role" != clarify ] || schema="$BF_RECEIPT_LIB/../agents/clarify.schema.json"
  "$binary" check-receipt "$schema" "$receipt" || rc=$?
  case "$rc" in 0|3) ;; 1) return 1 ;; *) return 75 ;; esac
  jq -e --arg run "$run" --arg bead "$bead" --arg attempt "$attempt" \
    '.run_id==$run and .bead_id==$bead and (.attempt|tostring)==$attempt' "$receipt" >/dev/null || {
      echo 'receipt run_id, bead_id or attempt does not match the current assignment' >&2; return 1;
    }
  return "$rc"
}

# Mark a validated blocked attempt before gc observes the subject close.
# A gate runs after close, when its dispatcher already holds the subject.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  [ "$#" -eq 8 ] && [ "$1" = finish ] || { echo 'expected finish CITY RIG ROLE FILE RUN BEAD ATTEMPT' >&2; exit 2; }
  city="$2"; rig="$3"; role="$4"; file="$5"; run="$6"; bead="$7"; attempt="$8"
  rc=0
  bf_receipt_check "$role" "$file" "$run" "$bead" "$attempt" || rc=$?
  if [ "$rc" = 0 ] && [ "$role" = architect ]; then
    # The operator corrected an answer while the design was written: the agent
    # hears it while it still works, and its step stays open. When this cannot
    # tell, the planning gate decides (lib/corrections.rb).
    ruby --disable-gems "$BF_RECEIPT_LIB/design-flow.rb" unfollowed "$city" "$rig" '' '' "$run" "$file"
    [ "$?" != 5 ] || exit 1
  fi
  gc_bd=("${GC_BIN:-gc}" --city "$city" --rig "$rig" bd)
  case "$rc" in
    3)
      reason="$(jq -er '.blocked_reason' "$file")" || exit 1
      case "$role" in
        implementer|tester)
          step="$("${gc_bd[@]}" show "$bead" --json)" || exit 75
          root="$(jq -er 'if type=="array" then .[0] else . end | .metadata["gc.root_bead_id"]' <<< "$step")" || exit 75
          workflow="$("${gc_bd[@]}" show "$root" --json)" || exit 75
          member="$(jq -r 'if type=="array" then .[0] else . end | .metadata["gc.drain_member_id"] // empty' <<< "$workflow")" || exit 75
          if [ -n "$member" ]; then
            ruby --disable-gems "$BF_RECEIPT_LIB/unit-failure.rb" "$city" "$rig" "$run" "$member" "$reason" || exit 75
          fi ;;
      esac
      # gc runs no check on an attempt that closed failed, and starts the next
      # one whatever its failure class: lower the step's bound first.
      ruby --disable-gems "$BF_RECEIPT_LIB/gate-halt.rb" "$city" "$rig" "$bead" "$reason" || exit 75 ;;
    0|1) ;; # A malformed receipt goes to the gate for a normal retry.
    2) exit 2 ;; # No bulletfarm-cc: a person must install it.
    *) exit 75 ;;
  esac
  if [ "$rc" = 3 ]; then "${gc_bd[@]}" close "$bead"; else
    /bin/bash "$BF_RECEIPT_LIB/budget-finish.sh" "$city" "$rig" "$run" "$bead" pipeline
  fi
fi
