# shellcheck shell=bash
# Validate a role's artifact offline, including the identity of its gc attempt.
BF_RECEIPT_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# bf_cc_binary — print the absolute path of the bulletfarm-cc that validates
# receipts: BULLETFARM_CC_BIN when set (and only it), else bulletfarm-cc on
# PATH, else the copy an installed pack keeps beside bin/bulletfarm, else a
# checkout's build. Status 1 when there is none.
bf_cc_binary() {
  local found="" candidate
  if [ -n "${BULLETFARM_CC_BIN:-}" ]; then
    found="$(command -v "$BULLETFARM_CC_BIN")" || return 1
  elif ! found="$(command -v bulletfarm-cc)"; then
    for candidate in "${BF_RECEIPT_LIB%/*}/bin/bulletfarm-cc" "${BF_RECEIPT_LIB%/*}/control-center/bin/bulletfarm-cc"; do
      if [ -f "$candidate" ] && [ -x "$candidate" ]; then found="$candidate"; break; fi
    done
    [ -n "$found" ] || return 1
  fi
  case "$found" in /*) ;; *) found="$PWD/$found" ;; esac
  printf '%s\n' "$found"
}

# bf_gate_env — print the line an installed gate script starts with so that
# its check finds the bulletfarm-cc its installer found. Gas City runs a
# gate's exec check with only PATH, TMPDIR, GC_* and BEADS_* passed (see
# docs/forge.md), so BULLETFARM_CC_BIN and the installer's PATH do not reach
# it. Prints nothing when there is no binary: the check then reports it.
bf_gate_env() {
  local binary
  binary="$(bf_cc_binary)" || return 0
  printf 'export BULLETFARM_CC_BIN=%q\n' "$binary"
}

bf_receipt_check() {
  [ "$#" -eq 5 ] || { echo 'expected ROLE FILE RUN BEAD ATTEMPT' >&2; return 75; }
  local role="$1" receipt="$2" run="$3" bead="$4" attempt="$5" rc=0 binary
  [[ "$role" =~ ^[a-z][a-z0-9-]*$ ]] || return 75
  binary="$(bf_cc_binary)" || { echo 'receipt validation requires bulletfarm-cc (set BULLETFARM_CC_BIN or put it on PATH)' >&2; return 75; }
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
            ruby --disable-gems "$BF_RECEIPT_LIB/unit-failure.rb" "$city" "$rig" "$run" "$member" || exit 75
          fi ;;
      esac
      "${gc_bd[@]}" update "$bead" --set-metadata gc.failure_class=hard \
        --set-metadata gc.outcome=fail --set-metadata "gc.failure_reason=$reason" >/dev/null || exit 75 ;;
    0|1) ;; # A malformed receipt goes to the gate for a normal retry.
    *) exit 75 ;;
  esac
  if [ "$rc" = 3 ]; then "${gc_bd[@]}" close "$bead"; else
    /bin/bash "$BF_RECEIPT_LIB/budget-finish.sh" "$city" "$rig" "$run" "$bead" pipeline
  fi
fi
