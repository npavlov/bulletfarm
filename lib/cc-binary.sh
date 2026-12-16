# shellcheck shell=bash
# lib/cc-binary.sh — find bulletfarm-cc, the control center binary that
# validates receipts, finishes budget steps and answers the inspection verbs.
# Every script that runs it resolves it here. Bash 3.2 compatible.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
BF_CC_BINARY_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# bf_cc_binary — print the absolute path of bulletfarm-cc: BULLETFARM_CC_BIN
# when set (and only it), else bulletfarm-cc on PATH, else the copy an
# installed pack keeps beside bin/bulletfarm (tools/install.sh, Homebrew),
# else a checkout's build. Status 1 when there is none.
bf_cc_binary() {
  local found="" candidate
  if [ -n "${BULLETFARM_CC_BIN:-}" ]; then
    found="$(command -v "$BULLETFARM_CC_BIN")" || return 1
  elif ! found="$(command -v bulletfarm-cc)"; then
    for candidate in "${BF_CC_BINARY_LIB%/*}/bin/bulletfarm-cc" "${BF_CC_BINARY_LIB%/*}/control-center/bin/bulletfarm-cc"; do
      if [ -f "$candidate" ] && [ -x "$candidate" ]; then found="$candidate"; break; fi
    done
    [ -n "$found" ] || return 1
  fi
  case "$found" in /*) ;; *) found="$PWD/$found" ;; esac
  printf '%s\n' "$found"
}

# bf_cc_missing CONTEXT — explain on stderr, after CONTEXT, why
# bf_cc_binary found nothing and how to fix it.
bf_cc_missing() {
  if [ -n "${BULLETFARM_CC_BIN:-}" ]; then
    printf 'bulletfarm: %s: BULLETFARM_CC_BIN=%s is not an executable; point it at bulletfarm-cc or unset it\n' "$1" "$BULLETFARM_CC_BIN" >&2
  else
    printf 'bulletfarm: %s: bulletfarm-cc not found on PATH, in %s/bin or in %s/control-center/bin; install Bullet Farm (tools/install.sh), build it (make -C control-center build) or set BULLETFARM_CC_BIN to its path\n' \
      "$1" "${BF_CC_BINARY_LIB%/*}" "${BF_CC_BINARY_LIB%/*}" >&2
  fi
}

# bf_gate_env — print the line an installed gate script starts with so that
# its check finds the bulletfarm-cc its installer found. Gas City runs a
# gate's exec check with only PATH, TMPDIR, GC_* and BEADS_* passed (see
# docs/forge.md), so BULLETFARM_CC_BIN and the installer's PATH do not reach
# it. Prints nothing when there is no binary: the check then reports it.
bf_gate_env() {
  local binary
  binary="$(bf_cc_binary)" || return 0
  printf 'export BULLETFARM_CC_BIN=%q\n' "$(bf_installed_path "$binary")"
}
