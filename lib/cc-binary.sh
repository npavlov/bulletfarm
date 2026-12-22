# shellcheck shell=bash
# lib/cc-binary.sh — find bulletfarm-cc, the control center binary that
# validates receipts, finishes budget steps and answers the inspection verbs.
# Every script that runs it resolves it here. Bash 3.2 compatible.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
. "$(dirname "${BASH_SOURCE[0]}")/gate-env.sh"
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

# bf_gate_env CITY — print the lines an installed gate script starts with, so
# that its check finds the operator's tools and the bulletfarm-cc its installer
# found: gc passes neither the installer's PATH nor BULLETFARM_CC_BIN to it
# (lib/gate-env.sh). A city without a recorded PATH, one made by an earlier
# version, gets this shell's; a gate that installs the next step's gate has
# only its own. With no binary the check reports it.
bf_gate_env() {
  local binary
  [ -n "${BF_GATE_STARTED:-}" ] || [ -s "$(bf_gate_path_file "$1")" ] || bf_gate_path_record "$1" || true
  bf_gate_path_line "$1"
  binary="$(bf_cc_binary)" || return 0
  printf 'export BULLETFARM_CC_BIN=%q\n' "$(bf_installed_path "$binary")"
}
