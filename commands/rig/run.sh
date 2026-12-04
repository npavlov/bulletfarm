#!/usr/bin/env bash
set -euo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$PACK_DIR/lib/cli.sh"
. "$PACK_DIR/lib/city-dir.sh"
. "$PACK_DIR/lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" -eq 0 ] || { cat "$PACK_DIR/commands/rig/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
bad() { bf_err "rig: $*"; exit 2; }
[ "$#" -gt 0 ] || bad "expected add, list or remove"
action="$1"; shift
city="$(bf_city_dir)" || exit 2
case "$action" in
  list)
    [ "$#" -eq 0 ] || bad "list takes no arguments"
    opts=()
    [ "$BF_JSON" -eq 0 ] || opts+=(--json)
    exec "${GC_BIN:-gc}" --city "$city" rig list ${opts[@]+"${opts[@]}"} ;;
  add)
    [ "$BF_JSON" -eq 0 ] || bad "--json is only available for list"
    exec "$BASH" "$PACK_DIR/lib/rig-wizard.sh" add "$@" ;;
  remove)
    [ "$BF_JSON" -eq 0 ] || bad "--json is only available for list"
    [ "$#" -le 1 ] || bad "remove expects one rig name"
    name="${1:-${BULLETFARM_RIG:-}}"
    if [ -z "$name" ] && [ -n "${BULLETFARM_RIG_DIR:-}" ]; then
      name="$(bf_rig_at_dir "$city" "$BULLETFARM_RIG_DIR")" || bad "directory is not bound in this city"
    fi
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || bad "remove needs the name of the rig to detach"
    lock="$city/.bulletfarm-init.lock"
    mkdir "$lock" || { bf_err "another setup holds $lock"; exit 1; }
    tmp=""
    cleanup() { [ -z "$tmp" ] || rm -f "$tmp"; rmdir "$lock"; }
    trap cleanup EXIT
    settings="$city/.gc/bulletfarm.conf"
    if [ -f "$settings" ] && git config --file "$settings" --get-regexp "^rig\\.$name\\." >/dev/null; then
      tmp="$(mktemp "$city/.gc/bulletfarm.conf.XXXXXX")"
      cp -f "$settings" "$tmp"
      git config --file "$tmp" --remove-section "rig.$name"
    fi
    "${GC_BIN:-gc}" --city "$city" rig remove "$name"
    [ -z "$tmp" ] || mv -f "$tmp" "$settings" ;;
  *) bad "unknown action: $action (expected add, list or remove)" ;;
esac
