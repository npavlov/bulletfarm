# shellcheck shell=bash
# lib/tiers.sh — model tiers and harnesses.
#
# Agents name a tier, never a model. The tier -> model table is the city's
# providers.toml (template: city/providers.toml). This library is the check
# that keeps both sides honest:
#
#   bf_tier_valid TIER            true for strong | standard | cheap
#   bf_harness_valid NAME         true for claude | codex
#   bf_check_providers FILE       every harness maps exactly the tiers
#   bf_check_agent_tiers PACKDIR  every agent names a known tier
#   bf_harness_command FILE NAME  the program that starts a harness by hand
#
# Checks print one line per problem on stderr and return 1 if there was any.

[ -n "${BF_TIERS_SH:-}" ] && return 0
BF_TIERS_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

BF_TIERS="strong standard cheap"
BF_HARNESSES="claude codex"

_bf_in_list() {
  # _bf_in_list WORD LIST...
  local w="$1" x; shift
  for x in "$@"; do [ "$x" = "$w" ] && return 0; done
  return 1
}

# shellcheck disable=SC2086 # the lists are space-separated words on purpose
bf_tier_valid() { [ -n "${1:-}" ] && _bf_in_list "$1" $BF_TIERS; }
# shellcheck disable=SC2086
bf_harness_valid() { [ -n "${1:-}" ] && _bf_in_list "$1" $BF_HARNESSES; }

# _bf_model_choices FILE HARNESS — print "value<TAB>flag_args" for each choice
# of the model option of [providers.HARNESS], skipping the omit = true entry
# that only removes the built-in list.
_bf_model_choices() {
  awk -v h="$2" '
    function flush() {
      if (inopt && iskey && !omit) printf "%s", buf
      inopt = 0; iskey = 0; omit = 0; buf = ""
    }
    /^[[:space:]]*\[/ {
      flush()
      line = $0; gsub(/[[:space:]]/, "", line)
      if (line == "[[providers." h ".options_schema]]") inopt = 1
      next
    }
    inopt && /^[[:space:]]*key[[:space:]]*=[[:space:]]*"model"/ { iskey = 1; next }
    inopt && /^[[:space:]]*omit[[:space:]]*=[[:space:]]*true/   { omit = 1; next }
    inopt && /value[[:space:]]*=/ {
      v = $0; sub(/.*value[[:space:]]*=[[:space:]]*"/, "", v); sub(/".*/, "", v)
      f = ""
      if ($0 ~ /flag_args[[:space:]]*=/) { f = $0; sub(/.*flag_args[[:space:]]*=[[:space:]]*/, "", f); sub(/\].*/, "]", f) }
      buf = buf v "\t" f "\n"
      next
    }
    END { flush() }
  ' "$1"
}

# _bf_provider_default_model FILE HARNESS — option_defaults.model of
# [providers.HARNESS] (inline-table form), empty when unset.
_bf_provider_default_model() {
  awk -v h="$2" '
    /^[[:space:]]*\[/ { line = $0; gsub(/[[:space:]]/, "", line); inblock = (line == "[providers." h "]"); next }
    inblock && /^[[:space:]]*option_defaults[[:space:]]*=/ && match($0, /model[[:space:]]*=[[:space:]]*"[^"]*"/) {
      m = substr($0, RSTART, RLENGTH); sub(/^[^"]*"/, "", m); sub(/"$/, "", m); print m; exit
    }
  ' "$1"
}

# _bf_model_option_default FILE HARNESS — the `default` of the tier model
# option (the entry without omit = true), empty when unset.
_bf_model_option_default() {
  awk -v h="$2" '
    function flush() { if (inopt && iskey && !omit && d != "") print d; inopt = 0; iskey = 0; omit = 0; d = "" }
    /^[[:space:]]*\[/ {
      flush()
      line = $0; gsub(/[[:space:]]/, "", line)
      if (line == "[[providers." h ".options_schema]]") inopt = 1
      next
    }
    inopt && /^[[:space:]]*key[[:space:]]*=[[:space:]]*"model"/ { iskey = 1; next }
    inopt && /^[[:space:]]*omit[[:space:]]*=[[:space:]]*true/   { omit = 1; next }
    inopt && /^[[:space:]]*default[[:space:]]*=/ { d = $0; sub(/^[^"]*"/, "", d); sub(/".*$/, "", d); next }
    END { flush() }
  ' "$1" | head -n 1
}

bf_check_providers() {
  local file="$1" bad=0 h t choices values v
  if [ ! -f "$file" ]; then
    bf_err "providers file not found: $file"
    return 1
  fi
  for h in $BF_HARNESSES; do
    if ! grep -Eq "^[[:space:]]*\\[providers\\.$h\\][[:space:]]*$" "$file"; then
      bf_err "$file: no [providers.$h]"
      bad=1
      continue
    fi
    choices="$(_bf_model_choices "$file" "$h")"
    values="$(printf '%s\n' "$choices" | cut -f1 | grep -v '^$' || true)"
    for t in $BF_TIERS; do
      if ! printf '%s\n' "$values" | grep -qx "$t"; then
        bf_err "$file: [providers.$h] does not map tier '$t' to a model"
        bad=1
      fi
    done
    for v in $values; do
      if ! bf_tier_valid "$v"; then
        bf_err "$file: [providers.$h] model choice '$v' is not a tier ($BF_TIERS)"
        bad=1
      fi
    done
    if printf '%s\n' "$choices" | awk -F '\t' 'NF && $1 != "" && $2 !~ /--model/ { found = 1 } END { exit !found }'; then
      bf_err "$file: [providers.$h] a tier has no '--model <id>' flag_args"
      bad=1
    fi
    # The tier for agents that name none. gc 1.5.1 does not reject an unknown
    # option default at config load (`gc config show --validate` passes).
    v="$(_bf_model_option_default "$file" "$h")"
    if ! bf_tier_valid "$v"; then
      bf_err "$file: [providers.$h] the model option's default '${v}' is not a tier ($BF_TIERS)"
      bad=1
    fi
    # omit = true drops "model" from option_defaults too, so a model written
    # there is dead config that only looks like it does something.
    v="$(_bf_provider_default_model "$file" "$h")"
    if [ -n "$v" ]; then
      bf_err "$file: [providers.$h] option_defaults.model ('$v') is ignored by gc; set the model option's default instead"
      bad=1
    fi
  done
  return $bad
}

# _bf_agent_model FILE — print the option_defaults.model of one agent.toml,
# inline-table or [option_defaults] form. Empty when unset.
_bf_agent_model() {
  awk '
    /^[[:space:]]*option_defaults[[:space:]]*=/ {
      if (match($0, /model[[:space:]]*=[[:space:]]*"[^"]*"/)) {
        m = substr($0, RSTART, RLENGTH); sub(/^[^"]*"/, "", m); sub(/"$/, "", m)
        print m; exit
      }
    }
    /^[[:space:]]*\[/ { intable = ($0 ~ /^[[:space:]]*\[option_defaults\][[:space:]]*$/); next }
    intable && /^[[:space:]]*model[[:space:]]*=/ {
      m = $0; sub(/^[^"]*"/, "", m); sub(/".*$/, "", m); print m; exit
    }
  ' "$1"
}

bf_check_agent_tiers() {
  local pack="$1" bad=0 f role model found=0
  for f in "$pack"/agents/*/agent.toml; do
    [ -f "$f" ] || continue
    found=1
    role="$(basename "$(dirname "$f")")"
    model="$(_bf_agent_model "$f")"
    if [ -z "$model" ]; then
      bf_err "agent '$role': option_defaults.model must name a tier ($BF_TIERS)"
      bad=1
    elif ! bf_tier_valid "$model"; then
      bf_err "agent '$role': model '$model' is not a tier ($BF_TIERS); agents name tiers, never models"
      bad=1
    fi
  done
  if [ "$found" -eq 0 ]; then
    bf_err "no agents found under $pack/agents"
    return 1
  fi
  return $bad
}

# bf_city_harness CITY — the workspace provider selected at setup.
bf_city_harness() {
  awk '
  /^[[:space:]]*\[/ { inws = ($0 ~ /^[[:space:]]*\[workspace\][[:space:]]*$/); next }
  inws && /^[[:space:]]*provider[[:space:]]*=/ { v = $0; sub(/^[^"]*"/, "", v); sub(/".*$/, "", v); print v; exit }
' "$1/city.toml"
}

# bf_harness_command FILE HARNESS — the program that starts HARNESS: the
# `command` of [providers.HARNESS] in the city's providers.toml when one is
# set (its first word: arguments and model flags are not taken), else the
# harness name. Used to start an operator's own harness by hand, not agents.
bf_harness_command() {
  local cmd=""
  if [ -f "$1" ]; then
    cmd="$(awk -v h="$2" '
      /^[[:space:]]*\[/ { line = $0; gsub(/[[:space:]]/, "", line); inblock = (line == "[providers." h "]"); next }
      inblock && /^[[:space:]]*command[[:space:]]*=[[:space:]]*"/ { v = $0; sub(/^[^"]*"/, "", v); sub(/".*$/, "", v); print v; exit }
    ' "$1")"
  fi
  cmd="${cmd%% *}"
  printf '%s\n' "${cmd:-$2}"
}
