#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "${1:-}" = runs ] || { [ "${1:-}" = list ] && [ "${2:-}" = --activity ]; }; then
  . "$dir/../../lib/control-api.sh"
  . "$dir/../order/activity.sh"
  if [ "$1" = runs ]; then
    shift
    bf_order_runs "$@"
  else
    [ "$#" -eq 2 ] || { cat "$dir/help.md" >&2; exit 2; }
    bf_order_list_activity qa
  fi
  exit $?
fi
city="$(bf_city_dir)" || exit 2
. "$dir/../../lib/rig-dir.sh"
if [ "${1:-}" = verify ]; then
  shift
  exec ruby --disable-gems "$dir/verify.rb" "$city" "$(bf_site_rigs "$city")" "$BF_JSON" "$@"
fi
BF_ORDER_KIND=qa BF_ORDER_RIGS="$(bf_site_rigs "$city")" exec ruby --disable-gems "$dir/../order/manage.rb" "$city/orders" "$BF_JSON" "$@"
