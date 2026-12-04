#!/usr/bin/env bash
# Collect the answers for the first rig, then create the city once approved.
set -euo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$PACK_DIR/lib/cli.sh"

bf_cli_parse "$@" || exit 2
[ "$BF_HELP" -eq 0 ] || { cat "$PACK_DIR/commands/init/help.md"; exit 0; }
bad() { bf_err "init: $*"; exit 2; }
[ "$BF_JSON" -eq 0 ] || bad "--json is unavailable"
exec "$BASH" "$PACK_DIR/lib/rig-wizard.sh" init ${BF_ARGS[@]+"${BF_ARGS[@]}"}
