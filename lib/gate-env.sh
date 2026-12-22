# shellcheck shell=bash
# lib/gate-env.sh — the environment a gate runs in, and how it finds the
# operator's tools there.
#
# gc runs a gate's exec check with HOME set to the city and a PATH it builds
# itself (conditionPATH in gc's internal/convergence/condition.go): the
# folders of bd, gc, dolt and jq, then /usr/local/bin:/usr/bin:/bin. It is
# neither the supervisor's PATH nor the operator's, so a tool in ~/go/bin,
# ~/.cargo/bin or a version manager's folder is out of its reach. The city
# therefore records the operator's PATH once, in <city>/.gc/bulletfarm/gate-path,
# and everything that must agree reads that one file: every installed gate
# script when it starts, profile verification, the scout's tool check and
# preflight.
#
#   bf_gate_path_record CITY    add this shell's PATH to the record. Called by
#                               what the operator runs to set a city up: create.sh,
#                               rig add, upgrade-city and profile verify
#   bf_gate_path_line CITY      the line of a gate script that applies the record
#   bf_gate_path CITY           the PATH a gate of CITY has
#   bf_gate_sandbox CITY CMD... run CMD in the environment of a gate of CITY

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

bf_gate_path_file() { printf '%s\n' "$1/.gc/bulletfarm/gate-path"; }

# This shell's folders come first, then the ones recorded before: a caller
# with a poorer PATH (the panel's service, another terminal) takes no tool
# away from the gates. Folders that are gone are dropped.
bf_gate_path_record() {
  local file old="" tmp dir
  file="$(bf_gate_path_file "$1")"
  [ ! -r "$file" ] || IFS= read -r old < "$file" || true
  mkdir -p "${file%/*}" && tmp="$(mktemp "$file.XXXXXX")" || return 1
  printf '%s\n' "$PATH:$old" | tr ':' '\n' | while IFS= read -r dir; do
    case "$dir" in /*) [ ! -d "$dir" ] || printf '%s\n' "$dir" ;; esac
  done | awk '!seen[$0]++' | paste -s -d : - > "$tmp" && mv -f "$tmp" "$file" ||
    { rm -f "$tmp"; bf_err "cannot record the PATH of gates in $file"; return 1; }
}

# gc's own PATH stays behind the record, so the gate always has gc and bd.
bf_gate_path_line() {
  local file
  file="$(printf '%q' "$(bf_gate_path_file "$1")")"
  # shellcheck disable=SC2016
  printf 'if [ -r %s ] && IFS= read -r bf_gate_path < %s; then export PATH="$bf_gate_path:$PATH"; fi\n' "$file" "$file"
}

# gc's rule, from this shell's PATH.
_bf_gc_check_path() {
  local name found
  for name in bd gc dolt jq; do
    found="$(type -P "$name")" && printf '%s:' "${found%/*}"
  done
  printf '/usr/local/bin:/usr/bin:/bin\n'
}

# Without a record yet, this shell's PATH: the next gate installed records it.
bf_gate_path() {
  local file recorded=""
  file="$(bf_gate_path_file "$1")"
  [ ! -r "$file" ] || IFS= read -r recorded < "$file" || true
  printf '%s:%s\n' "${recorded:-$PATH}" "$(_bf_gc_check_path)"
}

# HOME is the city; the gate's PATH, TMPDIR and every GC_* and BEADS_*
# variable pass; nothing else does (no terminal prompt either).
bf_gate_sandbox() {
  local city="$1" name pass=()
  shift
  for name in $(compgen -e); do
    case "$name" in GC_*|BEADS_*) pass+=("$name=${!name}") ;; esac
  done
  env -i PATH="$(bf_gate_path "$city")" HOME="$city" TMPDIR="${TMPDIR:-/tmp}" ${pass[@]+"${pass[@]}"} "$@" </dev/null
}
