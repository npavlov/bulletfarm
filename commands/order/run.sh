#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "${1:-}" = list ] && [ "${2:-}" = --activity ]; then
  [ "$#" -eq 2 ] || { cat "$dir/help.md" >&2; exit 2; }
  . "$dir/../../lib/control-api.sh"
  . "$dir/activity.sh"
  bf_order_list_activity review
  exit $?
fi
city="$(bf_city_dir)" || exit 2
if [ "${1:-}" = scheduled ]; then
  [ "$#" -eq 1 ] || { cat "$dir/help.md" >&2; exit 2; }
  result="$("${GC_BIN:-gc}" --city "$city" order list --json)" || exit 2
  if [ "$BF_JSON" = 1 ]; then
    printf '%s\n' "$result"
  else
    jq -r 'if (.orders|length)==0 then "No scheduled orders." else
      (["ORDER","ENABLED","TRIGGER","SCHEDULE"], (.orders[] |
      [.scoped_name // .name, .enabled, .trigger, (.interval // .schedule // .on // "")])) | @tsv end' <<< "$result"
  fi
  exit $?
fi
BF_ORDER_RIGS="$(bf_site_rigs "$city")" exec ruby --disable-gems "$dir/manage.rb" "$city/orders" "$BF_JSON" "$@"
