#!/usr/bin/env bash
# gc bulletfarm preflight — is this machine and city ready for a run?
#
# Runs every check, prints one line per check, then exits:
#   0  every check passed
#   1  at least one check failed (the FAIL lines say which and why)
#   2  preflight could not run: bad usage, or the city cannot be found
#
# Checks: gc and bd versions; the pack the city names (city-pack; when it is
# gone gc cannot load the city, so the checks stop there); the tier table and
# the agents' tiers; the default harness CLI and Claude authentication; rig
# binding; the model and effort every role starts with (one "role" line each,
# then the effort check); .beads/ not tracked by the rig's git; reachable,
# durability-pinned bead stores; a confirmed project profile, also on the
# target branch, which is fetched (profile-branch), and the programs its
# checks need, on the PATH of gates (gate-programs), and no path of this machine
# in its commands (profile-paths, a warning only); a writable worktree base;
# for Claude Code, the operator's trust in the rig's folder (claude-trust) and
# that no instruction file, plugin or MCP server from outside the rig reaches
# agents (agent-rules);
# the rig's forge repository (forge-repo); the city's forge env file when
# present (forge-env); and, in the environment gc gives a gate (HOME is the
# city, no terminal, none of this shell's variables), the prerequisites of each
# final check the profile declares (one final_checks.NAME line each), the forge
# CLI login (forge) and a dry-run push of the rig's HEAD to origin (forge-push).
#
# Flags: --city DIR, --rig NAME|PATH, --json (one JSON object on stdout:
# {"city", "ready", "checks": [{"name", "ok", "detail", "fix"}], "roles":
# [{"role", "harness", "tier", "model", "effort", "override"}]}; "detail" says
# what a check found, "fix" how to fix a failed one, empty when it passed;
# a FAIL line joins them with "; "); see docs/cli.md.
# --setup leaves out the project profile check, for setup's own preflight
# (the profile is confirmed after the scout drafts it), and the push check
# while the rig has no commit yet.
#
# Environment: BULLETFARM_CITY_DIR, BULLETFARM_RIG, BULLETFARM_RIG_DIR,
# BULLETFARM_WORKTREE_BASE (see lib/city-dir.sh and lib/rig-dir.sh), and
# BULLETFARM_FORGE, _REPO, _HOST over the rig's settings (docs/forge.md).

set -uo pipefail

PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
# shellcheck source=lib/common.sh
. "$PACK_DIR/lib/common.sh"
# shellcheck source=lib/cli.sh
. "$PACK_DIR/lib/cli.sh"

bf_cli_parse "$@" || exit 2
if [ "$BF_HELP" -eq 1 ]; then
  sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi
SETUP=0
for arg in ${BF_ARGS[@]+"${BF_ARGS[@]}"}; do
  case "$arg" in
    --setup) SETUP=1 ;;
    *) printf 'preflight: unknown argument: %s\n' "$arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/city-dir.sh
. "$PACK_DIR/lib/city-dir.sh"
# shellcheck source=lib/rig-dir.sh
. "$PACK_DIR/lib/rig-dir.sh"
. "$PACK_DIR/lib/rig-origin.sh"
# shellcheck source=lib/beads.sh
. "$PACK_DIR/lib/beads.sh"
# shellcheck source=lib/rig-setup.sh
. "$PACK_DIR/lib/rig-setup.sh"
# shellcheck source=lib/tiers.sh
. "$PACK_DIR/lib/tiers.sh"
# shellcheck source=lib/city-pack.sh
. "$PACK_DIR/lib/city-pack.sh"
# shellcheck source=lib/agent-isolation.sh
. "$PACK_DIR/lib/agent-isolation.sh"

# gc sets GC_BIN to the gc that invoked this command; prefer it.
GC="${GC_BIN:-gc}"

FAILED=0
CHECKS_JSON="" ROLES_JSON=""
record() {
  # record NAME OK DETAIL [FIX] — one check, as a line of text or a JSON
  # element. DETAIL says what the check found; FIX, for a failed check, how to
  # fix it. The text line joins them with "; ".
  local fix="${4:-}"
  [ "$2" -eq 1 ] && fix=""
  if [ "$BF_JSON" -eq 1 ]; then
    CHECKS_JSON="${CHECKS_JSON:+$CHECKS_JSON,}{\"name\":$(bf_json_str "$1"),\"ok\":$(bf_json_bool "$2"),\"detail\":$(bf_json_str "$3"),\"fix\":$(bf_json_str "$fix")}"
  elif [ "$2" -eq 1 ]; then
    printf 'ok    %-16s %s\n' "$1" "$3"
  else
    printf 'FAIL  %-16s %s%s\n' "$1" "$3" "${fix:+; $fix}"
  fi
}
pass() { record "$1" 1 "$2"; }
fail() { record "$1" 0 "$2" "${3:-}"; FAILED=1; }

# finish — the result, on stdout and as the exit status.
finish() {
  local ready=0
  [ "$FAILED" -eq 0 ] && ready=1
  if [ "$BF_JSON" -eq 1 ]; then
    printf '{"city":%s,"ready":%s,"checks":[%s],"roles":[%s]}\n' \
      "$(bf_json_str "$CITY_DIR")" "$(bf_json_bool "$ready")" "$CHECKS_JSON" "$ROLES_JSON"
  elif [ "$ready" -eq 1 ]; then
    printf 'preflight: ready\n'
  else
    printf 'preflight: not ready\n'
  fi
  [ "$ready" -eq 1 ] && exit 0
  exit 1
}

CITY_DIR="$(bf_city_dir)" || exit 2
[ "$BF_JSON" -eq 1 ] || printf 'city  %s\n' "$CITY_DIR"

# --- tool versions -------------------------------------------------------------
check_version() {
  # check_version NAME BINARY MINIMUM
  local name="$1" bin="$2" min="$3" out have
  if ! command -v "$bin" >/dev/null 2>&1; then
    fail "$name" "$bin not found on PATH" "install $bin $min or newer and put it on PATH"
    return
  fi
  out="$("$bin" version 2>&1)" || true
  have="$(bf_first_version "$out")"
  if [ -z "$have" ]; then
    fail "$name" "cannot read a version from '$bin version'" "check that '$bin version' runs and prints a version; install $bin $min or newer"
  elif bf_version_ge "$have" "$min"; then
    pass "$name" "$have (>= $min)"
  else
    fail "$name" "$have is older than $min" "upgrade $bin to $min or newer"
  fi
}
MIN_GC="$(bf_pack_min_gc)"
if [ -z "$MIN_GC" ]; then
  fail gc-version "no requires_gc in $PACK_DIR/pack.toml" "reinstall the Bullet Farm pack, whose pack.toml names the gc it requires"
else
  check_version gc-version "$GC" "$MIN_GC"
fi
check_version bd-version bd "$BF_MIN_BD"

# --- the city's pack --------------------------------------------------------------
problem="$(bf_city_pack_problem "$CITY_DIR" "$PACK_DIR")"
bf_city_pack "$CITY_DIR"
if [ -z "$problem" ]; then
  pass city-pack "the city runs Bullet Farm ${BF_PACK_VERSION:+$BF_PACK_VERSION }from $BF_PACK_SOURCE"
elif [ "$BF_PACK_STATE" = pinned ]; then
  # A run works there today, so it is ready; doctor fails this.
  pass city-pack "${problem%%
*}; ${problem#*
}"
else
  fail city-pack "${problem%%
*}" "${problem#*
}"
  [ "$BF_PACK_STATE" != missing ] || finish
fi
if bf_temporary_dir "$CITY_DIR"; then
  pass city-location "$CITY_DIR is under a temporary directory: the system empties it, and the city is lost (docs/operator-guide.md, \"A city was lost\"). Keep only a trial there"
fi
# What an idle city costs (gc 1.5.1's order mol-dog-stale-db).
if "$GC" --city "$CITY_DIR" order list --json 2>/dev/null | jq -e 'any(.orders[]?; .name == "mol-dog-stale-db" and .enabled != false)' >/dev/null 2>&1; then
  pass idle-cost "gc's order mol-dog-stale-db starts a model session every four hours even when no run is active; the pack's order dolt-cleanup does the same without a model, so add mol-dog-stale-db to skip under [orders] in $CITY_DIR/city.toml (bulletfarm upgrade-city does it)"
fi

# --- tiers and harness ------------------------------------------------------------
if msg="$(bf_check_providers "$CITY_DIR/providers.toml" 2>&1)"; then
  pass tiers "providers.toml maps $BF_TIERS for $BF_HARNESSES"
else
  fail tiers "$(printf '%s' "$msg" | sed 's/^bulletfarm: //' | tr '\n' ';')" \
    "set it in $CITY_DIR/providers.toml as $PACK_DIR/city/providers.toml does"
fi
# A city keeps the providers.toml it was made with. Its tiers are its own
# business, so a difference never fails, but it is said.
check_tier_defaults() {
  local differences note
  [ -f "$CITY_DIR/providers.toml" ] || return 0
  differences="$(bf_tier_differences "$CITY_DIR/providers.toml" "$PACK_DIR/city/providers.toml")"
  [ -n "$differences" ] || return 0
  note="the city's tiers differ from the pack's defaults: $(printf '%s\n' "$differences" | bf_tier_differences_text)"
  case "$differences" in
    *former*) note="$note. bulletfarm --city '$CITY_DIR' upgrade-city --apply-tiers moves the earlier defaults and leaves your own choices" ;;
  esac
  pass tier-defaults "$note"
}
check_tier_defaults
if msg="$(bf_check_agent_tiers "$PACK_DIR" 2>&1)"; then
  pass agent-tiers "every agent names a tier"
else
  fail agent-tiers "$(printf '%s' "$msg" | sed 's/^bulletfarm: //' | tr '\n' ';')" \
    "give each agent in $PACK_DIR/agents a tier ($BF_TIERS) as its model, never a model name, or reinstall the pack"
fi

HARNESS="$(bf_city_harness "$CITY_DIR")"
if ! bf_harness_valid "$HARNESS"; then
  fail harness "city.toml [workspace] provider is '${HARNESS}', expected one of: $BF_HARNESSES" \
    "set provider in the [workspace] table of $CITY_DIR/city.toml to one of: $BF_HARNESSES"
elif ! command -v "$HARNESS" >/dev/null 2>&1; then
  fail harness "default harness '$HARNESS' is not on PATH" \
    "install the $HARNESS CLI and put it on PATH, or set the [workspace] provider in $CITY_DIR/city.toml to another harness"
else
  pass harness "$HARNESS ($(command -v "$HARNESS"))"
  if [ "$HARNESS" = claude ]; then
    # auth status reads the CLI's login state without starting a model session.
    if "$HARNESS" auth status </dev/null >/dev/null 2>&1; then
      pass harness-auth "Claude Code is authenticated"
    else
      fail harness-auth "Claude Code could not confirm authentication" "run claude auth status, or log in with claude auth login"
    fi
    # auth status reads the operator's user settings, which agents do not load.
    file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" missing=""
    while read -r key; do
      [ -n "$key" ] || continue
      case "$key" in
        env.*) [ -n "$(_bf_provider_env "$CITY_DIR/providers.toml" claude "${key#env.}")" ] && continue ;;
      esac
      missing="${missing:+$missing, }$key"
    done <<EOF
$(bf_claude_personal_access "$file" | tr ',' '\n' | tr -d ' ')
EOF
    if [ -n "$missing" ]; then
      pass agent-access "agents do not load $file, which sets $missing: if they cannot start or reach their model, put what they need in env under [providers.claude] in $CITY_DIR/providers.toml"
    else
      pass agent-access "agents use nothing from the operator's own Claude Code settings"
    fi
    # Only Manual QA's browser scenarios need it; runs and reviews do not.
    if command -v npx >/dev/null 2>&1; then
      pass qa-browser "npx starts the Playwright MCP server for browser scenarios in AI Manual QA"
    else
      pass qa-browser "npx is not on PATH, so AI Manual QA reports browser scenarios as untested; install Node.js 20 or newer to run them"
    fi
  fi
fi

# --- rig ------------------------------------------------------------------------
RIG_OK=0
errf="$(mktemp "${TMPDIR:-/tmp}/bf-preflight.XXXXXX")"
if bf_resolve_rig "$CITY_DIR" 2>"$errf"; then
  RIG_OK=1
  if [ "$(bf_city_name "$CITY_DIR")" = "$BF_RIG_NAME" ]; then
    fail rig "the city is named '$BF_RIG_NAME' too, and gc starts no agent for a rig named like its city" \
      "rename the city: gc unregister '$CITY_DIR', set workspace_name in $CITY_DIR/.gc/site.toml to another name, then gc start '$CITY_DIR'"
  else
    pass rig "$BF_RIG_NAME -> $BF_RIG_DIR"
  fi
else
  fail rig "$(sed 's/^bulletfarm: //' "$errf" | tr '\n' ';')" \
    "name a rig bound to this city with --rig NAME|PATH (or BULLETFARM_RIG), or add one with bulletfarm rig add"
fi
rm -f "$errf"

# --- model and effort per role --------------------------------------------------
# What a new session of each role starts with, resolved the way gc launches it
# (city patches included), so the operator sees what every agent runs on
# before a run spends a token.
check_roles() {
  local rig="" config table role harness tier model effort override missing=""
  [ "$RIG_OK" -eq 1 ] && rig="$BF_RIG_NAME"
  config="$("$GC" --city "$CITY_DIR" config show --json 2>/dev/null)" || config=""
  table="$(bf_role_table "$PACK_DIR" "$CITY_DIR" "$rig" "$config")"
  while IFS="$(printf '\t')" read -r role harness tier model effort override; do
    [ -n "$role" ] || continue
    if [ -z "$model" ] || ! bf_effort_valid "$effort"; then
      missing="${missing:+$missing, }$role"
    fi
    if [ "$BF_JSON" -eq 1 ]; then
      ROLES_JSON="${ROLES_JSON:+$ROLES_JSON,}{\"role\":$(bf_json_str "$role"),\"harness\":$(bf_json_str "$harness"),\"tier\":$(bf_json_str "$tier"),\"model\":$(bf_json_str "$model"),\"effort\":$(bf_json_str "$effort"),\"override\":$(bf_json_bool "$([ -n "$override" ] && echo 1 || echo 0)")}"
    else
      printf 'role  %-24s %-6s %-8s %-18s effort %s%s\n' "$role" "${harness:--}" "${tier:--}" "${model:--}" "${effort:--}" \
        "$([ -n "$override" ] && printf ' (role override)')"
    fi
  done <<EOF
$table
EOF
  if [ -n "$missing" ]; then
    fail effort "no model or no effort ($BF_EFFORTS) for: $missing" "map every tier to a model and an effort in $CITY_DIR/providers.toml"
    return
  fi
  # One summary for readers without the role lines (--json, the panel).
  pass effort "every role starts with an explicit model and effort, not the operator's settings: $(printf '%s\n' "$table" \
    | awk -F '\t' 'NF { k = $4 " " $5 ($6 != "" ? " (" $1 ")" : ""); if (!(k in n)) o[++c] = k; n[k]++ }
        END { for (i = 1; i <= c; i++) printf "%s%s x%d", (i > 1 ? ", " : ""), o[i], n[o[i]] }')"
}
check_roles

# gc rewrites the rig store's files in <rig>/.beads: git must not track them, or
# must keep the tracked ones out of the checkout (lib/beads.sh).
check_rig_beads() {
  local tracked target upstream=""
  target="$("$GC" --city "$CITY_DIR" rig list --json 2>/dev/null | jq -r --arg rig "$BF_RIG_NAME" \
    '.rigs[]? | select(.name == $rig and .hq != true) | .default_branch // empty' 2>/dev/null)"
  [ -z "$target" ] || upstream="$(git -C "$BF_RIG_DIR" ls-tree -r --name-only "refs/remotes/origin/$target" -- .beads 2>/dev/null | head -n 1)"
  tracked="$(bf_rig_tracked_beads "$BF_RIG_DIR")"
  if bf_rig_beads_hidden "$BF_RIG_DIR"; then
    if [ -n "$tracked" ] && [ -n "$target" ] && [ -z "$upstream" ] &&
        git -C "$BF_RIG_DIR" rev-parse -q --verify "refs/remotes/origin/$target" >/dev/null 2>&1; then
      pass rig-beads "the project's .beads/ is kept out of the checkout; origin's $target no longer tracks it, so a pull in $BF_RIG_DIR deletes the bead store's config.yaml and metadata.json: copy them before it and put them back after"
    else
      pass rig-beads "the project's .beads/ is kept out of the checkout, apart from the rig's bead store"
    fi
  elif [ -z "$tracked" ] && [ -n "$upstream" ]; then
    # git takes the store for ignored files and would write the project's over it.
    fail rig-beads "origin's $target tracks .beads/, and switching $BF_RIG_DIR to it would overwrite the rig's bead store" \
      "git -C '$BF_RIG_DIR' sparse-checkout set --no-cone '/*' '!/.beads/' && git -C '$BF_RIG_DIR' config --worktree sparse.expectFilesOutsideOfPatterns true"
  elif [ -z "$tracked" ]; then
    pass rig-beads ".beads/ is not tracked by the rig's git repository"
  else
    fail rig-beads "the rig tracks $(printf '%s\n' "$tracked" | wc -l | tr -d ' ') files under .beads/ in git, which gc rewrites" \
      "bind a separate clone, where setup keeps them out of the checkout, or stop tracking them (git -C '$BF_RIG_DIR' rm -r --cached .beads, then commit); see docs/decisions/rig-store.md"
  fi
}
[ "$RIG_OK" -ne 1 ] || check_rig_beads

# --- bead stores ---------------------------------------------------------------------
check_store() {
  # check_store LABEL DIR READ-COMMAND...
  local label="$1" dir="$2" create; shift 2
  if [ ! -f "$dir/.beads/config.yaml" ]; then
    create="create the city's store with gc init, as city/create.sh does (a city made with --render-only has none)"
    [ "$label" = city ] || create="bind the rig with bulletfarm rig add, which creates its store"
    fail "store-$label" "no bead store at $dir/.beads" "$create"
    return
  fi
  if ! bf_store_pinned "$dir"; then
    fail "store-$label" "dolt.auto-commit is not pinned on in $dir/.beads/config.yaml" \
      "set dolt.auto-commit: on in $dir/.beads/config.yaml, as city/create.sh does"
    return
  fi
  if "$@" >/dev/null 2>&1; then
    pass "store-$label" "pinned and reachable ($dir/.beads)"
  else
    fail "store-$label" "pinned but a read failed" "start the city (gc start '$CITY_DIR'), then run preflight again"
  fi
}
# Reads go through `gc bd`, which routes to the right store: cwd-scoped for
# the city store, --rig for the rig store.
read_city_store() { (cd "$CITY_DIR" && "$GC" bd list --limit 1 --json); }
read_rig_store() { "$GC" --city "$CITY_DIR" bd --rig "$BF_RIG_NAME" list --limit 1 --json; }
check_store city "$CITY_DIR" read_city_store
if [ "$RIG_OK" -eq 1 ]; then
  check_store rig "$BF_RIG_DIR" read_rig_store
  # A remote would let bd copy the run's beads into the project's repository,
  # or the project's own backlog into the rig store. An unreadable store is
  # store-rig's finding.
  if remotes="$(bf_rig_store_remotes "$CITY_DIR" "$BF_RIG_NAME")"; then
    if [ -z "$remotes" ]; then
      pass rig-store-remote "the rig's bead store has no Dolt remote"
    else
      fail rig-store-remote "the rig's bead store has a Dolt remote: $(printf '%s' "$remotes" | tr '\n' ';')" \
        "check that the store holds only this city's beads (gc --city '$CITY_DIR' bd --rig '$BF_RIG_NAME' list), then remove the remote: gc --city '$CITY_DIR' bd --rig '$BF_RIG_NAME' sql \"call dolt_remote('remove','${remotes%% *}')\""
    fi
  fi
fi

# --- project profile -------------------------------------------------------------
# Dispatch refuses a rig whose profile is unconfirmed, so a run is not ready
# without one. Setup runs preflight before the scout has drafted a profile:
# --setup leaves this check out.
#
# Each final check the confirmed profile declares ([final_checks.NAME]) gets
# a line: its prerequisite commands run from the rig checkout in the
# environment gc gives a gate, as the final gate runs them. A required check
# whose prerequisites fail fails preflight, since the final gate would stop
# there; an advisory one passes with what the gate will skip.
check_final_checks() {
  local json probed name available advisory reason command
  # shellcheck source=lib/rig-credentials.sh
  . "$PACK_DIR/lib/rig-credentials.sh"
  json="$(mktemp "${TMPDIR:-/tmp}/bf-preflight-profile.XXXXXX")" || return
  if ! bf_profile_json "$BF_RIG_DIR/.bulletfarm/profile.toml" > "$json" 2>/dev/null; then
    rm -f "$json"
    fail final-checks "the confirmed project profile cannot be read" "review it with bulletfarm profile show"
    return
  fi
  if ! probed="$(bf_gate_sandbox "$CITY_DIR" ruby --disable-gems "$PACK_DIR/lib/final-checks.rb" probe "$BF_RIG_DIR" "$json" 2>&1)"; then
    rm -f "$json"
    fail final-checks "cannot check the final checks' prerequisites: $(printf '%s' "$probed" | tr '\n' ';')" \
      "check that ruby is on PATH, then run preflight again"
    return
  fi
  rm -f "$json"
  while IFS="$(printf '\t')" read -r name available advisory command reason; do
    [ -n "$name" ] || continue
    if [ "$available" = true ]; then
      pass "$name" "its prerequisites hold as gates run them; the final gate runs $command"
    elif [ "$advisory" = true ]; then
      pass "$name" "unavailable to gates ($reason); it is advisory, so the final gate records it as skipped and leaves it to Manual QA"
    else
      fail "$name" "unavailable to gates: $reason; the final gate stops before publishing" \
        "make the prerequisite available to gates (HOME is the city, PATH is the one in $CITY_DIR/.gc/bulletfarm/gate-path, and only TMPDIR, GC_* and BEADS_* pass), or set $name.advisory = true in .bulletfarm/profile.toml and approve it"
    fi
  done <<EOF
$(jq -r '.[] | [.name, (.available | tostring), (.advisory | tostring), .command, (.reason // "")] | map(gsub("[\t\n]"; " ")) | join("\t")' <<< "$probed")
EOF
}
# The programs the profile's checks need, looked for where a gate looks
# (lib/gate-env.sh): a gate that lacks one stops its step for a person.
check_gate_programs() {
  local rows kind name program found needed="" noted="" here="" fix
  if ! rows="$(bf_profile_missing_programs "$CITY_DIR" "$BF_RIG_NAME" "$BF_RIG_DIR" 2>&1)"; then
    fail gate-programs "cannot check the programs gates need: $(printf '%s' "$rows" | tr '\n' ';')" \
      "make ruby and jq available to gates: run bulletfarm profile verify from a shell that finds them"
    return
  fi
  while IFS="$(printf '\t')" read -r kind name program; do
    [ -n "$program" ] || continue
    if [ "$kind" = noted ]; then noted="${noted:+$noted, }$program ($name)"; continue; fi
    needed="${needed:+$needed, }$program ($name)"
    ! found="$(type -P "$program")" || here="${here:+$here, }$found"
  done <<EOF
$rows
EOF
  if [ -n "$needed" ]; then
    fix="install it, then run bulletfarm profile verify from a shell that finds it, which adds that shell's folders to the PATH of gates"
    [ -z "$here" ] || fix="this shell finds $here: run bulletfarm profile verify here, which adds this shell's folders to the PATH of gates"
    fail gate-programs "gates do not find $needed on their PATH" "$fix"
  else
    pass gate-programs "gates find the programs the project's checks start${noted:+; they do not find $noted, which the scout listed for an earlier version of that command}"
  fi
}
# A path of this machine in the committed file works here, so this passes with
# a warning (lib/profile-paths.rb).
check_profile_paths() {
  local warning
  warning="$(bf_profile_json "$BF_RIG_DIR/.bulletfarm/profile.toml" 2>/dev/null |
    ruby --disable-gems "$PACK_DIR/lib/profile-paths.rb" "$CITY_DIR" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" 2>/dev/null)" ||
    warning="cannot check the project's commands for paths of this machine"
  [ -n "$warning" ] || warning="the project's commands name no path of this machine"
  pass profile-paths "$warning"
}
# A run reads the profile committed at its starting commit, so dispatch
# refuses a target branch that does not carry the confirmed one. The branch
# is the rig's default, fetched the way dispatch fetches it.
check_profile_branch() {
  local target revision msg
  target="$("$GC" --city "$CITY_DIR" rig list --json 2>/dev/null | jq -r --arg rig "$BF_RIG_NAME" \
    '.rigs[]? | select(.name == $rig and .hq != true) | .default_branch // empty' 2>/dev/null)"
  if [ -z "$target" ]; then
    fail profile-branch "gc knows no default branch for rig $BF_RIG_NAME, so dispatch has no target branch" \
      "set default_branch under the rig's [[rigs]] entry in $CITY_DIR/city.toml"
    return
  fi
  if ! msg="$(GIT_TERMINAL_PROMPT=0 git -C "$BF_RIG_DIR" fetch --quiet --no-tags --no-write-fetch-head origin \
      "+refs/heads/$target:refs/remotes/origin/$target" </dev/null 2>&1)"; then
    fail profile-branch "cannot fetch the target branch $target from origin, as dispatch does: $(printf '%s' "$msg" | tail -n 1)" \
      "check that origin has the branch $target and that git -C '$BF_RIG_DIR' fetch origin $target works"
    return
  fi
  revision="$(git -C "$BF_RIG_DIR" rev-parse "refs/remotes/origin/$target^{commit}" 2>/dev/null)"
  if msg="$(bf_profile_confirmed_at "$CITY_DIR" "$BF_RIG_NAME" "$BF_RIG_DIR" "$revision" 2>&1)"; then
    pass profile-branch "origin's $target carries the confirmed project profile"
  else
    msg="${msg#bulletfarm: }"
    fail profile-branch "dispatch to $target would be refused: ${msg%%;*}" \
      "commit .bulletfarm/profile.toml as confirmed to $target and push it, or, when the branch has the right one, pull it and confirm it with bulletfarm profile verify and approve"
  fi
}
if [ "$RIG_OK" -eq 1 ] && [ "$SETUP" -eq 0 ]; then
  # shellcheck source=lib/profile.sh
  . "$PACK_DIR/lib/profile.sh"
  if msg="$(bf_profile_status "$CITY_DIR" "$BF_RIG_NAME" "$BF_RIG_DIR" 2>&1)"; then
    pass profile "the confirmed project profile is installed"
    check_profile_branch
    check_gate_programs
    check_profile_paths
    check_final_checks
  else
    fail profile "$(printf '%s' "$msg" | sed 's/^bulletfarm: //' | tr '\n' ';')" "review it with bulletfarm profile show, verify and approve"
  fi
fi

# --- worktree base -------------------------------------------------------------
if [ "$RIG_OK" -eq 1 ]; then
  probe="$BF_WORKTREE_BASE/.bulletfarm-preflight.$$"
  if mkdir -p "$BF_WORKTREE_BASE" 2>/dev/null && : > "$probe" 2>/dev/null; then
    rm -f "$probe"
    if bf_temporary_dir "$BF_WORKTREE_BASE" && ! bf_temporary_dir "$CITY_DIR"; then
      pass worktree-base "$BF_WORKTREE_BASE is writable, but under a temporary directory: the system empties it, and unpublished work in it is lost"
    else
      pass worktree-base "$BF_WORKTREE_BASE is writable"
    fi
  else
    fail worktree-base "cannot write to $BF_WORKTREE_BASE" \
      "make $BF_WORKTREE_BASE writable, or set BULLETFARM_WORKTREE_BASE to a writable directory"
  fi
fi

# --- Claude Code agents: the operator's trust, and nobody else's rules ------
# Claude Code asks once per repository whether its folder is trusted. No agent
# can answer, so one that starts there exits. The consent is the operator's:
# name the step, never record it for them.
check_claude_trust() {
  if bf_claude_trusts "$BF_RIG_DIR"; then
    pass claude-trust "Claude Code trusts $(bf_claude_trust_dir "$BF_RIG_DIR")"
  else
    fail claude-trust "Claude Code has not been told to trust $(bf_claude_trust_dir "$BF_RIG_DIR"), so agents exit at its question 'Trust this folder?'" \
      "$(bf_claude_trust_step "$BF_RIG_DIR")"
  fi
}
# Claude Code reads instruction files in every directory above the worktree, the
# operator's ~/.claude/CLAUDE.md among them (lib/agent-isolation.rb). First what
# the city's settings leave in, then what Claude Code itself reports.
check_agent_rules() {
  local files rc=0 fix="run bulletfarm --city '$CITY_DIR' upgrade-city, which keeps them out in $CITY_DIR/.claude/settings.json"
  if ! files="$(bf_agent_rules_leaks "$CITY_DIR" 2>&1)"; then
    fail agent-rules "$(printf '%s' "$files" | sed 's/^bulletfarm: //' | tail -n 1)" "correct $CITY_DIR/.claude/settings.json"
    return
  fi
  if [ -z "$files" ]; then
    files="$(bf_agent_rules_probe "$CITY_DIR" "$BF_WORKTREE_BASE" "$HARNESS" 2>/dev/null)" || rc=$?
  fi
  if [ -n "$files" ]; then
    case "$files" in
      /*) ;;
      *) fix="set args_append under [providers.claude] in $CITY_DIR/providers.toml as $PACK_DIR/city/providers.toml does" ;;
    esac
    fail agent-rules "agents load what is not the rig's: $(printf '%s\n' "$files" | paste -sd , - | sed 's/,/, /g')" "$fix"
  elif [ "$rc" -eq 0 ]; then
    pass agent-rules "Claude Code loads no instruction file, plugin or MCP server from outside the rig"
  else
    pass agent-rules "the city's settings keep instruction files outside the rig out; Claude Code did not report what it loads, so this is not confirmed"
  fi
}
if [ "$RIG_OK" -eq 1 ] && [ "$HARNESS" = claude ] && command -v claude >/dev/null 2>&1; then
  check_claude_trust
  check_agent_rules
fi

# --- forge CLI -------------------------------------------------------------------
# The forge is GitHub or GitLab, from BULLETFARM_FORGE, the rig's settings
# (rig.<name>.forge in .gc/bulletfarm.conf) or the rig's origin remote: a
# github.com host means GitHub, a host containing "gitlab" means GitLab. Any
# other host needs the setting. The repository comes the same way
# (BULLETFARM_FORGE_REPO, rig.<name>.repository, the origin's path); a run
# cannot publish its draft without both.
if [ "$RIG_OK" -eq 1 ]; then
  bf_rig_forge
  host="$BF_FORGE_HOSTNAME"
  forge="$BF_FORGE_KIND"
  # The forge login and the push are checked the way a gate runs them.
  # shellcheck source=lib/rig-credentials.sh
  . "$PACK_DIR/lib/rig-credentials.sh"
  FORGE_ENV="$BULLETFARM_FORGE_ENV"
  GATE_CLI_CONFIG="${BULLETFARM_FORGE_CONFIG_DIR:-}"
  GATE_CLI_DIR="$(unset GH_CONFIG_DIR GLAB_CONFIG_DIR XDG_CONFIG_HOME; bf_forge_cli_config_dir "$forge" "$GATE_CLI_CONFIG" 2>/dev/null)"
  # gate_probe VERB ARGS... — rig-credentials.sh VERB in the gate's
  # environment; its output in GATE_OUT, its status in GATE_RC.
  gate_probe() {
    GATE_OUT="$(bf_gate_sandbox "$CITY_DIR" /bin/bash "$PACK_DIR/lib/rig-credentials.sh" "$@" 2>&1)"
    GATE_RC=$?
    return "$GATE_RC"
  }
  if [ -e "$FORGE_ENV" ] || [ -L "$FORGE_ENV" ]; then
    if problem="$(bf_forge_env_load "$FORGE_ENV" || printf '%s' "$BF_FORGE_ENV_ERROR")" && [ -z "$problem" ]; then
      pass forge-env "gates read forge tokens from $FORGE_ENV"
    else
      fail forge-env "$problem" \
        "make $FORGE_ENV a regular file you own with mode 600 (chmod 600) and only KEY=VALUE lines for $BF_FORGE_ENV_KEYS, or remove it"
    fi
  fi
  # A failed gate probe that names an unusable forge env file (status 97).
  env_fix="correct $FORGE_ENV as the forge-env check says, then run preflight again"
  setting="rig.$BF_RIG_NAME.forge in $BF_RIG_SETTINGS"
  set_forge="set $setting (or BULLETFARM_FORGE) to github or gitlab"
  case "$forge" in
    github) cli=gh ;;
    gitlab) cli=glab ;;
    "")
      if ! git -C "$BF_RIG_DIR" remote get-url origin >/dev/null 2>&1; then
        fail forge "rig has no origin remote" "add one, or $set_forge"
      elif [ -z "$host" ]; then
        fail forge "the origin remote names no forge host" "$set_forge"
      else
        fail forge "cannot tell the forge of '$host'" "$set_forge"
      fi
      cli="" ;;
    *) fail forge "the forge is '$forge' ($setting or BULLETFARM_FORGE), which is neither github nor gitlab" "$set_forge"; cli="" ;;
  esac
  if [ -n "$cli" ]; then
    if problem="$(bf_rig_forge_check)"; then
      pass forge-repo "$forge repository $BF_FORGE_REPOSITORY${host:+ on $host}"
    else
      fail forge-repo "$problem" \
        "set rig.$BF_RIG_NAME.repository (and .host for a self-hosted forge) in $BF_RIG_SETTINGS, or BULLETFARM_FORGE_REPO and BULLETFARM_FORGE_HOST"
    fi
  fi
  if [ -n "$cli" ] && [ -n "$host" ] && [[ ! "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]]; then
    cli=""  # forge-repo named the host setting; do not pass it to the CLI
  fi
  if [ -n "$cli" ]; then
    if ! command -v "$cli" >/dev/null 2>&1; then
      fail forge "$forge needs '$cli', which is not on PATH" "install $cli and put it on PATH"
    elif gate_probe auth-status "$cli" "$host" "$forge" "$GATE_CLI_CONFIG" "$FORGE_ENV"; then
      pass forge "$cli logged in${host:+ to $host} as gates see it (HOME=$CITY_DIR, $cli configuration ${GATE_CLI_DIR:-unknown})"
    elif [ "$GATE_RC" = 97 ]; then
      fail forge "$GATE_OUT" "$env_fix"
    else
      token=GH_TOKEN; [ "$cli" = gh ] || token=GITLAB_TOKEN
      storage=""; [ "$cli" != gh ] || storage=' --insecure-storage'
      fail forge "$cli is not logged in${host:+ to $host} as gates see it: gc runs gates with HOME set to the city, so $cli reads its login from ${GATE_CLI_DIR:-its default directory} (rig.$BF_RIG_NAME.forgeConfigDir in $BF_RIG_SETTINGS) and cannot read a login kept only in the keychain" \
        "run $cli auth login${host:+ --hostname $host}$storage, or put $token=<token> in $FORGE_ENV (chmod 600)"
    fi
  fi
fi

# --- forge push ------------------------------------------------------------------
# The publication gate pushes the run branch to the rig's origin. Preflight
# pushes the rig's HEAD the same way with --dry-run, which authenticates and
# writes nothing, in the environment gc gives a gate (bf_gate_sandbox: HOME is
# the city, no terminal, none of this shell's variables). Setup runs before a
# fresh repository's first commit, which has nothing to push yet.
if [ "$RIG_OK" -eq 1 ]; then
  if [ "$SETUP" -eq 1 ] && ! git -C "$BF_RIG_DIR" rev-parse -q --verify 'HEAD^{commit}' >/dev/null 2>&1; then
    :
  else
    gate_probe push-probe "$BF_RIG_DIR" "$forge" "$GATE_CLI_CONFIG" "$FORGE_ENV"
    case "$GATE_RC" in
      0) pass forge-push "origin accepts a push from the rig as gates push (dry run to $BF_PUSH_PROBE_REF)" ;;
      3) fail forge-push "the rig has no commit to test a push with" "commit to it, then run preflight again" ;;
      4) fail forge-push "the rig has no origin remote, and the publication gate pushes the run branch to origin" \
           "add one: git -C '$BF_RIG_DIR' remote add origin <url>" ;;
      97) fail forge-push "$GATE_OUT" "$env_fix" ;;
      *)
        line="$(bf_push_failure_line "$GATE_OUT")"
        if bf_push_auth_failure "$GATE_OUT"; then
          fail forge-push "origin refused to authenticate a push as gates push (${line:-no output})" \
            "$(bf_rig_credentials_advice "$BF_RIG_DIR" "$forge" "$FORGE_ENV")"
        else
          fail forge-push "a dry-run push to origin failed: ${line:-no output}" \
            "check that origin is reachable and accepts a push from the rig: git -C '$BF_RIG_DIR' push --dry-run origin HEAD:$BF_PUSH_PROBE_REF"
        fi ;;
    esac
  fi
fi

finish
