# shellcheck shell=bash
# lib/city-pack.sh — which Bullet Farm pack a city runs, and whether that
# still works. A city names its pack by path, `source` under
# [imports.bulletfarm] in its pack.toml; gc 1.5.1 cannot load a city whose
# path is gone, not even to read its beads.
#
#   bf_city_pack CITY        sets BF_PACK_SOURCE (as pack.toml has it),
#                            BF_PACK_VERSION ("" when unknown) and
#                            BF_PACK_STATE:
#                              current  the path upgrades keep, or a checkout
#                              pinned   one installed version's own directory:
#                                       the city stays on it, and breaks when
#                                       an upgrade removes it
#                              missing  no pack there
#                              none     pack.toml imports no bulletfarm
#   bf_city_pack_problem CITY PACK
#                            what is wrong on line 1 and the fix on line 2;
#                            nothing when the state is current
#   bf_city_active_runs CITY the runs with an open Bullet Farm workflow, one
#                            ID per line; status 1 when gc cannot say

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=lib/rig-dir.sh
. "$(dirname "${BASH_SOURCE[0]}")/rig-dir.sh"

bf_city_pack() {
  local dir
  BF_PACK_VERSION=""
  BF_PACK_SOURCE="$(awk '
    /^[[:space:]]*\[/ { on = ($0 ~ /^[[:space:]]*\[imports\.bulletfarm\][[:space:]]*(#.*)?$/); next }
    on && /^[[:space:]]*source[[:space:]]*=/ {
      sub(/^[^=]*=[[:space:]]*/, ""); quote = substr($0, 1, 1); $0 = substr($0, 2)
      print substr($0, 1, index($0, quote) - 1); exit
    }' "$1/pack.toml" 2>/dev/null)"
  case "$BF_PACK_SOURCE" in
    '') BF_PACK_STATE=none; return ;;
    *://*|git@*) BF_PACK_STATE=current; return ;;  # gc fetches and caches it
    /*) dir="$BF_PACK_SOURCE" ;;
    *) dir="$1/$BF_PACK_SOURCE" ;;
  esac
  if [ ! -f "$dir/pack.toml" ]; then BF_PACK_STATE=missing; return; fi
  BF_PACK_VERSION="$(bf_pack_version "$dir")" || BF_PACK_VERSION=""
  if [ "$(bf_pack_installed "$dir")" = "$dir" ]; then BF_PACK_STATE=current; else BF_PACK_STATE=pinned; fi
}

bf_city_pack_problem() {
  local city="$1" installed
  installed="$(bf_pack_installed "$2")"
  bf_city_pack "$city"
  case "$BF_PACK_STATE" in
    current) return ;;
    missing) printf '%s\n' "$city/pack.toml names the Bullet Farm pack at $BF_PACK_SOURCE, which is not there (an upgrade removes the old version), so gc cannot load this city" ;;
    pinned) printf '%s\n' "$city/pack.toml names version ${BF_PACK_VERSION:-unknown} by its own directory, $BF_PACK_SOURCE: the city does not follow upgrades, and stops working when that directory is removed, as brew upgrade does" ;;
    none) printf '%s\n' "$city/pack.toml has no source under [imports.bulletfarm], so the city has no Bullet Farm agents" ;;
  esac
  printf "run bulletfarm --city '%s' upgrade-city, which points the city at %s and runs preflight\n" "$city" "$installed"
}

bf_city_active_runs() {
  local rig rows ids="" found
  while IFS="$(printf '\t')" read -r rig _; do
    [ -n "$rig" ] || continue
    rows="$("${GC_BIN:-gc}" --city "$1" --rig "$rig" bd list --include-ephemeral --limit 0 --has-metadata-key gc.formula_name --json 2>/dev/null)" || return 1
    found="$(jq -er '[.[] | select(.status != "closed" and .metadata["gc.kind"] == "workflow"
        and ((.metadata["gc.formula_name"] // "") | startswith("bulletfarm-")))
      | .metadata["gc.var.run_id"] // .metadata["gc.var.qa_run"] // .metadata["gc.var.review_bead"] // .metadata["gc.var.intake_id"] // .metadata["gc.input_convoy_id"] // .id]
      | unique | join("\n")' <<< "$rows" 2>/dev/null)" || return 1
    [ -z "$found" ] || ids="${ids:+$ids
}$found"
  done <<EOF
$(bf_site_rigs "$1")
EOF
  [ -z "$ids" ] || printf '%s\n' "$ids"
}
