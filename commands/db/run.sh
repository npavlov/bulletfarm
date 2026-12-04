#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$BF_JSON" = 1 ]; then bf_err "db: --json is unsupported"; exit 2; fi
city="$(bf_city_dir)" || exit 2
binary="${BULLETFARM_CC_BIN:-bulletfarm-cc}"
if ! command -v "$binary" >/dev/null 2>&1; then
  if [ -z "${BULLETFARM_CC_BIN:-}" ] && [ -x "$dir/../../control-center/bin/bulletfarm-cc" ]; then
    binary="$dir/../../control-center/bin/bulletfarm-cc"
  else
    bf_err "db: cannot find bulletfarm-cc; install the binary or set BULLETFARM_CC_BIN"
    exit 2
  fi
fi
exec "$binary" db --db "${BULLETFARM_CC_DB:-$city/.bulletfarm/control-center.db}" "$@"
