#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/cc-binary.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$BF_JSON" = 1 ]; then bf_err "db: --json is unsupported"; exit 2; fi
city="$(bf_city_dir)" || exit 2
binary="$(bf_cc_binary)" || { bf_cc_missing db; exit 2; }
exec "$binary" db --db "${BULLETFARM_CC_DB:-$city/.bulletfarm/control-center.db}" "$@"
