#!/usr/bin/env bash
set -uo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$#" -ne 1 ] || ! [[ "$1" =~ ^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$ ]]; then
  bf_err 'usage: review-sweep review-NAME'
  exit 2
fi
city="$(bf_city_dir)" || exit 2
exec ruby --disable-gems "$dir/sweep.rb" "$city" "${ORDER_DIR:-$city/orders}" "$1" "$(bf_site_rigs "$city")" "$BF_JSON"
