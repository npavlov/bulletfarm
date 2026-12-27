#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$#" -ge 2 ] || { cat "$dir/help.md" >&2; exit 2; }
run="$1"; shift
defaults=false; by="the operator"; answers='{}'; spec='{}'
while [ "$#" -gt 0 ]; do
  case "$1" in
    --defaults) defaults=true; shift ;;
    --answer)
      [ "$#" -ge 2 ] && [[ "$2" =~ ^q[1-5]= ]] || { echo 'answer: --answer needs ID=TEXT, e.g. q1="Use the existing table"' >&2; exit 2; }
      answers="$(jq -c --arg id "${2%%=*}" --arg text "${2#*=}" '. + {($id): $text}' <<< "$answers")"; shift 2 ;;
    --spec)
      [ "$#" -ge 2 ] && [[ "$2" =~ ^[^=]+=. ]] || { echo 'answer: --spec needs PATH=FILE, e.g. spec.md=./corrected.md' >&2; exit 2; }
      spec="$(jq -c --arg path "${2%%=*}" --arg file "${2#*=}" '. + {($path): $file}' <<< "$spec")"; shift 2 ;;
    --by) [ "$#" -ge 2 ] || exit 2; by="$2"; shift 2 ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
done
[ "$defaults" = true ] || [ "$answers" != '{}' ] || { echo 'answer: give --answer ID=TEXT or --defaults' >&2; exit 2; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
request="$(mktemp)"; trap 'rm -f "$request"' EXIT
jq -n --argjson answers "$answers" --argjson defaults "$defaults" --argjson spec "$spec" '{answers: $answers, defaults: $defaults, spec: $spec}' > "$request"
result="$(ruby --disable-gems "$dir/../../lib/design-flow.rb" answer "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run" "$request" "$by")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else printf '%s\n' "$result" | jq -r '"Run \(.run_id): questions \(.state); \(.phase)"'; fi
