#!/usr/bin/env bash
set -euo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$PACK_DIR/lib/cli.sh"
. "$PACK_DIR/lib/city-dir.sh"
. "$PACK_DIR/lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" -eq 0 ] || { cat "$PACK_DIR/commands/profile/help.md"; exit 0; }
city="$(bf_city_dir)" || exit 2
bf_resolve_rig "$city" || exit 2
exec ruby --disable-gems "$PACK_DIR/commands/profile/manage.rb" "$PACK_DIR" "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_JSON" ${BF_ARGS[@]+"${BF_ARGS[@]}"}
