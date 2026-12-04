#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
city="$(bf_city_dir)" || exit 2
exec ruby --disable-gems "$dir/manual.rb" "$city" "$(bf_site_rigs "$city")" "$BF_JSON" ${BF_ARGS[@]+"${BF_ARGS[@]}"}
