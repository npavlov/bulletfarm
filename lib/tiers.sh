# shellcheck shell=bash
# lib/tiers.sh — model tiers, reasoning effort and harnesses.
#
# Agents name a tier, never a model. The tier -> model and effort table is the
# city's providers.toml (template: city/providers.toml). This library is the
# check that keeps both sides honest:
#
#   bf_tier_valid TIER            true for strong | standard | cheap
#   bf_effort_valid LEVEL         true for low | medium | high | xhigh | max
#   bf_harness_valid NAME         true for claude | codex
#   bf_check_providers FILE       every harness maps exactly the tiers, each
#                                 to a model and an effort
#   bf_check_agent_tiers PACKDIR  every agent names a known tier (and a known
#                                 effort when it overrides its tier's)
#   bf_tier_model FILE H TIER     the model id a tier starts on harness H
#   bf_tier_effort FILE H TIER    the effort a tier starts with on harness H
#   bf_tier_differences FILE PACK-FILE
#                                 the tiers a city maps unlike the pack
#   bf_tier_differences_text      the same, read from stdin, as one line
#   bf_apply_tier_defaults FILE PACK-FILE
#                                 move the tiers still on an earlier default
#   bf_role_table PACK CITY RIG [CONFIG_JSON]
#                                 the model and effort every role starts with
#   bf_claude_personal_access FILE
#                                 what a Claude Code settings file holds that
#                                 an agent may need to reach its model
#   bf_harness_command FILE NAME  the program that starts a harness by hand
#
# Checks print one line per problem on stderr and return 1 if there was any.

[ -n "${BF_TIERS_SH:-}" ] && return 0
BF_TIERS_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

BF_TIERS="strong standard cheap"
BF_HARNESSES="claude codex"
# gc's effort vocabulary; both harnesses accept every level.
BF_EFFORTS="low medium high xhigh max"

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
# shellcheck disable=SC2086
bf_effort_valid() { [ -n "${1:-}" ] && _bf_in_list "$1" $BF_EFFORTS; }

# _bf_option_choices FILE HARNESS KEY — print "value<TAB>flag_args" for each
# choice of the KEY option of [providers.HARNESS], skipping the omit = true
# entry that only removes the built-in one.
_bf_option_choices() {
  awk -v h="$2" -v k="$3" '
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
    inopt && $0 ~ "^[[:space:]]*key[[:space:]]*=[[:space:]]*\"" k "\"" { iskey = 1; next }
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

# _bf_model_choices FILE HARNESS — the tier choices of the model option.
_bf_model_choices() { _bf_option_choices "$1" "$2" model; }

# _bf_option_entries FILE HARNESS — one line per options_schema entry of
# [providers.HARNESS], in declaration order: "key<TAB>omit<TAB>default",
# omit being 1 for an omit = true entry and 0 otherwise.
_bf_option_entries() {
  awk -v h="$2" '
    function flush() { if (inopt) printf "%s\t%d\t%s\n", key, omit, d; inopt = 0; key = ""; omit = 0; d = "" }
    /^[[:space:]]*\[/ {
      flush()
      line = $0; gsub(/[[:space:]]/, "", line)
      if (line == "[[providers." h ".options_schema]]") inopt = 1
      next
    }
    inopt && /^[[:space:]]*key[[:space:]]*=/ { key = $0; sub(/^[^"]*"/, "", key); sub(/".*$/, "", key); next }
    inopt && /^[[:space:]]*omit[[:space:]]*=[[:space:]]*true/ { omit = 1; next }
    inopt && /^[[:space:]]*default[[:space:]]*=/ { d = $0; sub(/^[^"]*"/, "", d); sub(/".*$/, "", d); next }
    END { flush() }
  ' "$1"
}

# _bf_flag_words FLAG_ARGS — the words of a TOML string array, one per line.
_bf_flag_words() {
  printf '%s\n' "$1" | sed 's/^[[:space:]]*\[//; s/\][[:space:]]*$//' | tr ',' '\n' \
    | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//' | grep -v '^[[:space:]]*$' || true
}

# _bf_flag_model FLAG_ARGS — the id after --model.
_bf_flag_model() { _bf_flag_words "$1" | awk 'prev == "--model" { print; exit } { prev = $0 }'; }

# _bf_flag_efforts HARNESS FLAG_ARGS — every effort level the arguments set,
# one per line, in the form HARNESS takes it: Claude Code `--effort LEVEL`,
# Codex `-c model_reasoning_effort=LEVEL`.
_bf_flag_efforts() {
  _bf_flag_words "$2" | awk -v h="$1" '
    h == "claude" && prev == "--effort" { print }
    h == "codex" && prev == "-c" && /^model_reasoning_effort=/ { v = $0; sub(/^model_reasoning_effort=/, "", v); gsub(/"/, "", v); print v }
    { prev = $0 }'
}

# _bf_effort_flag HARNESS — how the harness is given an effort, for messages.
_bf_effort_flag() {
  case "$1" in
    codex) printf '%s' '-c model_reasoning_effort=<level>' ;;
    *) printf '%s' '--effort <level>' ;;
  esac
}

# bf_tier_model FILE HARNESS TIER / bf_tier_effort FILE HARNESS TIER — what
# the tier's flag_args start a session with; empty when the file sets none.
bf_tier_model() {
  _bf_flag_model "$(_bf_model_choices "$1" "$2" | awk -F '\t' -v t="$3" '$1 == t { print $2; exit }')"
}
bf_tier_effort() {
  _bf_flag_efforts "$2" "$(_bf_model_choices "$1" "$2" | awk -F '\t' -v t="$3" '$1 == t { print $2; exit }')" | tail -n 1
}

# _bf_provider_default FILE HARNESS KEY — option_defaults.KEY of
# [providers.HARNESS] (inline-table form), empty when unset.
_bf_provider_default() {
  awk -v h="$2" -v k="$3" '
    /^[[:space:]]*\[/ { line = $0; gsub(/[[:space:]]/, "", line); inblock = (line == "[providers." h "]"); next }
    inblock && /^[[:space:]]*option_defaults[[:space:]]*=/ && match($0, "[{,[:space:]]" k "[[:space:]]*=[[:space:]]*\"[^\"]*\"") {
      m = substr($0, RSTART, RLENGTH); sub(/^[^"]*"/, "", m); sub(/"$/, "", m); print m; exit
    }
  ' "$1"
}
_bf_provider_default_model() { _bf_provider_default "$1" "$2" model; }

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
    _bf_check_efforts "$file" "$h" || bad=1
    if [ "$h" = claude ]; then _bf_check_isolation "$file" || bad=1; fi
  done
  return $bad
}

# _bf_check_isolation FILE — Claude Code agents start without the operator's
# own settings, hooks, plugins, skills, memory, MCP servers and account
# connectors. They run unattended on untrusted text, so what they can reach is
# what this file gives them.
_bf_check_isolation() {
  local file="$1" bad=0 words
  words="$(_bf_flag_words "$(_bf_provider_args "$file" claude)")"
  if [ "$(printf '%s\n' "$words" | awk 'prev == "--setting-sources" { v = $0 } { prev = $0 } END { print v }')" != project ]; then
    bf_err "$file: [providers.claude] args_append must hold \"--setting-sources\", \"project\"; without it every agent loads the operator's own settings, hooks, plugins and skills"
    bad=1
  fi
  if ! printf '%s\n' "$words" | grep -qx -- --strict-mcp-config; then
    bf_err "$file: [providers.claude] args_append must hold \"--strict-mcp-config\"; without it every agent can use the operator's MCP servers and account connectors, such as mail"
    bad=1
  fi
  if [ "$(_bf_provider_env "$file" claude CLAUDE_CODE_DISABLE_AUTO_MEMORY)" != "set:1" ]; then
    bf_err "$file: [providers.claude] must set env CLAUDE_CODE_DISABLE_AUTO_MEMORY = \"1\"; notes of earlier sessions would otherwise steer a run"
    bad=1
  fi
  return $bad
}

# _bf_provider_args FILE HARNESS — args_append of [providers.HARNESS], a
# one-line array; empty when unset.
_bf_provider_args() {
  awk -v h="$2" '
    /^[[:space:]]*\[/ { line = $0; gsub(/[[:space:]]/, "", line); inblock = (line == "[providers." h "]"); next }
    inblock && /^[[:space:]]*args_append[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); print; exit }
  ' "$1"
}

# _bf_check_efforts FILE HARNESS — every tier starts with exactly one valid
# effort; gc's built-in effort option is omitted (its default would apply
# to every tier) and replaced by a per-role override with no default that is
# declared after the model option, so that its flag comes last.
_bf_check_efforts() {
  local file="$1" h="$2" bad=0 t args efforts n v entries
  for t in $BF_TIERS; do
    args="$(_bf_model_choices "$file" "$h" | awk -F '\t' -v t="$t" '$1 == t { print $2; exit }')"
    [ -n "$args" ] || continue  # a missing tier is reported above
    efforts="$(_bf_flag_efforts "$h" "$args")"
    n="$(printf '%s' "$efforts" | grep -c . || true)"
    if [ "$n" -ne 1 ]; then
      bf_err "$file: [providers.$h] tier '$t' must set exactly one effort in its flag_args ($(_bf_effort_flag "$h"), one of: $BF_EFFORTS)"
      bad=1
    elif ! bf_effort_valid "$efforts"; then
      bf_err "$file: [providers.$h] tier '$t' effort '$efforts' is not one of: $BF_EFFORTS"
      bad=1
    fi
  done
  entries="$(_bf_option_entries "$file" "$h")"
  if ! printf '%s\n' "$entries" | awk -F '\t' '$1 == "effort" && $2 == 1 { f = 1 } END { exit !f }'; then
    bf_err "$file: [providers.$h] has no omit = true entry for the effort option; gc's built-in effort default would replace the tiers' effort"
    bad=1
  fi
  if ! printf '%s\n' "$entries" | awk -F '\t' '
      $1 == "model" && $2 == 0 { m = NR }
      $1 == "effort" && $2 == 0 { e = NR }
      END { exit !(m && e && e > m) }'; then
    bf_err "$file: [providers.$h] the effort override option must be declared after the model option, so that a role's effort comes after its tier's"
    bad=1
  fi
  v="$(printf '%s\n' "$entries" | awk -F '\t' '$1 == "effort" && $2 == 0 { print $3; exit }')"
  if [ -n "$v" ]; then
    bf_err "$file: [providers.$h] the effort option's default '$v' would override every tier's effort; leave it empty"
    bad=1
  fi
  while IFS="$(printf '\t')" read -r v args; do
    [ -n "$v" ] || continue
    if ! bf_effort_valid "$v"; then
      bf_err "$file: [providers.$h] effort choice '$v' is not one of: $BF_EFFORTS"
      bad=1
    elif [ "$(_bf_flag_efforts "$h" "$args")" != "$v" ]; then
      bf_err "$file: [providers.$h] effort choice '$v' must render $(_bf_effort_flag "$h" | sed "s/<level>/$v/")"
      bad=1
    fi
  done <<EOF
$(_bf_option_choices "$file" "$h" effort)
EOF
  # gc renders nothing for a value a closed option lacks, so a role naming a
  # missing level would silently keep its tier's effort: offer every level.
  for v in $BF_EFFORTS; do
    if ! _bf_option_choices "$file" "$h" effort | cut -f1 | grep -qx "$v"; then
      bf_err "$file: [providers.$h] the effort override option has no choice '$v'"
      bad=1
    fi
  done
  v="$(_bf_provider_default "$file" "$h" effort)"
  if [ -n "$v" ]; then
    bf_err "$file: [providers.$h] option_defaults.effort ('$v') is ignored by gc; set the effort in each tier's flag_args"
    bad=1
  fi
  # gc copies CLAUDE_CODE_EFFORT_LEVEL from its own environment into every
  # session, and Claude Code prefers it to --effort: the provider pins it empty.
  if [ "$h" = claude ] && [ "$(_bf_provider_env "$file" "$h" CLAUDE_CODE_EFFORT_LEVEL)" != "set:" ]; then
    bf_err "$file: [providers.$h] must pin env CLAUDE_CODE_EFFORT_LEVEL = \"\"; an inherited value would override every tier's effort"
    bad=1
  fi
  return $bad
}

# _bf_provider_env FILE HARNESS KEY — "set:VALUE" when [providers.HARNESS]
# sets env KEY (inline env = { ... } or a [providers.HARNESS.env] table), else
# nothing.
_bf_provider_env() {
  awk -v h="$2" -v k="$3" '
    function emit(s,   m) {
      if (match(s, "(^|[{,[:space:]])" k "[[:space:]]*=[[:space:]]*\"[^\"]*\"")) {
        m = substr(s, RSTART, RLENGTH); sub(/^[^"]*"/, "", m); sub(/"$/, "", m)
        print "set:" m; exit
      }
    }
    /^[[:space:]]*\[/ {
      line = $0; gsub(/[[:space:]]/, "", line)
      inblock = (line == "[providers." h "]"); intable = (line == "[providers." h ".env]"); next
    }
    inblock && /^[[:space:]]*env[[:space:]]*=/ { s = $0; sub(/^[^=]*=/, "", s); emit(s) }
    intable { emit($0) }
  ' "$1"
}

# _bf_agent_option FILE KEY — print option_defaults.KEY of one agent.toml,
# inline-table or [option_defaults] form. Empty when unset.
_bf_agent_option() {
  awk -v k="$2" '
    /^[[:space:]]*option_defaults[[:space:]]*=/ {
      if (match($0, "[{,[:space:]]" k "[[:space:]]*=[[:space:]]*\"[^\"]*\"")) {
        m = substr($0, RSTART, RLENGTH); sub(/^[^"]*"/, "", m); sub(/"$/, "", m)
        print m; exit
      }
    }
    /^[[:space:]]*\[/ { intable = ($0 ~ /^[[:space:]]*\[option_defaults\][[:space:]]*$/); next }
    intable && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" {
      m = $0; sub(/^[^"]*"/, "", m); sub(/".*$/, "", m); print m; exit
    }
  ' "$1"
}
_bf_agent_model() { _bf_agent_option "$1" model; }

bf_check_agent_tiers() {
  local pack="$1" bad=0 f role model effort found=0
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
    # Optional: a role that needs another effort than its tier's.
    effort="$(_bf_agent_option "$f" effort)"
    if [ -n "$effort" ] && ! bf_effort_valid "$effort"; then
      bf_err "agent '$role': effort '$effort' is not one of: $BF_EFFORTS"
      bad=1
    fi
  done
  if [ "$found" -eq 0 ]; then
    bf_err "no agents found under $pack/agents"
    return 1
  fi
  return $bad
}

# Mappings city/providers.toml shipped before: "harness tier model effort". Add
# the old line here whenever a default changes there. A city's tier that equals
# one was never edited; any other difference is the operator's own choice.
BF_FORMER_TIERS="claude strong claude-fable-5-2 high
claude standard claude-opus-5-5 high
claude cheap claude-sonnet-5-5 medium"

# bf_tier_differences FILE PACK-FILE — one line per tier FILE maps unlike the
# pack: "former|own<TAB>harness<TAB>tier<TAB>model<TAB>effort<TAB>default
# model<TAB>default effort". A tier FILE does not map is bf_check_providers' to
# report.
bf_tier_differences() {
  local h t model effort new_model new_effort kind
  for h in $BF_HARNESSES; do
    for t in $BF_TIERS; do
      model="$(bf_tier_model "$1" "$h" "$t")" effort="$(bf_tier_effort "$1" "$h" "$t")"
      new_model="$(bf_tier_model "$2" "$h" "$t")" new_effort="$(bf_tier_effort "$2" "$h" "$t")"
      [ -n "$model" ] && [ -n "$effort" ] || continue
      [ "$model $effort" != "$new_model $new_effort" ] || continue
      kind=own
      if printf '%s\n' "$BF_FORMER_TIERS" | grep -Fxq -e "$h $t $model $effort"; then kind=former; fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$kind" "$h" "$t" "$model" "$effort" "$new_model" "$new_effort"
    done
  done
}

bf_tier_differences_text() {
  awk -F '\t' '{
    printf "%s%s %s is %s %s, %s %s %s", (NR > 1 ? "; " : ""), $2, $3, $4, $5,
      ($1 == "former" ? "an earlier default, now" : "your own choice, the default is"), $6, $7
  }'
}

# bf_apply_tier_defaults FILE PACK-FILE — in FILE, give each tier still on an
# earlier default the pack's model and effort. Only those words change. Prints
# one line per tier moved.
bf_apply_tier_defaults() {
  local file="$1" tmp kind h t model effort new_model new_effort
  while IFS="$(printf '\t')" read -r kind h t model effort new_model new_effort; do
    [ "$kind" = former ] || continue
    tmp="$(mktemp "$file.XXXXXX")" || return 1
    cp -fp "$file" "$tmp" || return 1
    awk -v h="$h" -v t="$t" -v m="$model" -v e="$effort" -v nm="$new_model" -v ne="$new_effort" '
      function swap(old, new,   i) {
        i = index($0, old)
        if (i) $0 = substr($0, 1, i - 1) new substr($0, i + length(old))
      }
      /^[[:space:]]*\[/ { line = $0; gsub(/[[:space:]]/, "", line); inopt = (line == "[[providers." h ".options_schema]]") }
      inopt && /flag_args/ && $0 ~ "value[[:space:]]*=[[:space:]]*\"" t "\"" && index($0, "\"" m "\"") {
        swap("\"" m "\"", "\"" nm "\"")
        if (h == "codex") swap("model_reasoning_effort=" e, "model_reasoning_effort=" ne)
        else swap("\"--effort\", \"" e "\"", "\"--effort\", \"" ne "\"")
      }
      { print }
    ' "$file" > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
    printf 'providers.toml: %s %s is %s %s (was %s %s)\n' "$h" "$t" "$new_model" "$new_effort" "$model" "$effort"
  done <<EOF
$(bf_tier_differences "$file" "$2")
EOF
}

# bf_role_table PACK CITY RIG [CONFIG_JSON] — one line per pack role:
# "role<TAB>harness<TAB>tier<TAB>model<TAB>effort<TAB>override", the model and
# effort a new session of the role starts with. override is the role's own
# effort when it replaces its tier's, else empty. CONFIG_JSON is the output of
# `gc config show --json`, which includes the city's patches; without it (or
# when it does not list the rig's roles) the pack's agent.toml files and the
# default harness are read instead. A value that cannot be resolved is empty.
bf_role_table() {
  local pack="$1" city="$2" rig="$3" config="${4:-}" providers="$2/providers.toml"
  local workspace f role resolved harness tier effort override model rows=""
  workspace="$(bf_city_harness "$city" 2>/dev/null)"
  if [ -n "$config" ]; then
    rows="$(printf '%s' "$config" | jq -r --arg rig "$rig" '
      (.config.Workspace.Provider // "") as $ws
      | .config.Agents[]? | select(.Dir == $rig)
      | [.Name, ((.Provider // "") | if . == "" then $ws else . end),
         (.OptionDefaults.model // ""), (.OptionDefaults.effort // "")] | @tsv' 2>/dev/null)" || rows=""
  fi
  for f in "$pack"/agents/*/agent.toml; do
    [ -f "$f" ] || continue
    role="$(basename "$(dirname "$f")")"
    resolved="$(printf '%s\n' "$rows" | awk -F '\t' -v r="$role" '$1 == r { print; exit }')"
    if [ -n "$resolved" ]; then
      harness="$(printf '%s' "$resolved" | cut -f2)"
      tier="$(printf '%s' "$resolved" | cut -f3)"
      override="$(printf '%s' "$resolved" | cut -f4)"
    else
      harness="$workspace"
      tier="$(_bf_agent_model "$f")"
      override="$(_bf_agent_option "$f" effort)"
    fi
    [ -n "$tier" ] || tier="$(_bf_model_option_default "$providers" "$harness" 2>/dev/null)"
    model=""; effort=""
    if bf_harness_valid "$harness" && bf_tier_valid "$tier" && [ -f "$providers" ]; then
      model="$(bf_tier_model "$providers" "$harness" "$tier")"
      effort="$(bf_tier_effort "$providers" "$harness" "$tier")"
    fi
    [ -z "$override" ] || effort="$override"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$role" "$harness" "$tier" "$model" "$effort" "$override"
  done
}

# bf_claude_personal_access FILE — the keys of a Claude Code settings file
# that hold a login, provider, proxy or certificate, comma separated. Agents do
# not load the operator's user settings, so what one of these gives them must
# be in the city's providers.toml. Names only: the values may be secrets.
bf_claude_personal_access() {
  [ -f "$1" ] || return 0
  jq -r '[(["apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "gcpAuthRefresh"][] as $k | select(has($k)) | $k),
          ((.env // {}) | keys[] | select(test("^(ANTHROPIC_|AWS_|CLAUDE_CODE_(USE_|OAUTH_|CLIENT_|SKIP_.*_AUTH)|(HTTPS?|NO)_PROXY$|NODE_EXTRA_CA_CERTS$|CLOUD_ML_REGION$)"; "i")) | "env." + .)]
         | join(", ")' "$1" 2>/dev/null || true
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
