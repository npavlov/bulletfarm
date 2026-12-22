# shellcheck shell=bash
# Read a rig's .bulletfarm/profile.toml. See docs/profile.md.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
. "$(dirname "${BASH_SOURCE[0]}")/toml.sh"
. "$(dirname "${BASH_SOURCE[0]}")/gate-env.sh"

# bf_profile_json FILE — validated, normalized profile on stdout.
# Exit 0 for success, 1 for an invalid profile, 2 when the checker cannot run.
bf_profile_json() {
  local file="${1:-}" tokens
  [ -f "$file" ] && [ -r "$file" ] || { bf_err "profile is not readable: $file"; return 2; }
  command -v jq >/dev/null || { bf_err "profile validation requires jq"; return 2; }
  tokens="$(bf_toml_tokens "$file" "project profiles")" || return 2
  printf '%s\n' "$tokens" | jq -Rnc --arg file "$file" '
    def fail($line; $why): error("\($file):\($line): \($why)");
    def text: type == "string" and test("[^[:space:]]") and (contains("\u0000") | not);
    def strings: type == "array" and all(.[]; text) and (unique | length) == length;
    def pathglob:
      text and (startswith("/") | not) and (test("(^|/)(\\.\\.?)(/|$)|//") | not);
    def command_name: IN("install", "build", "test", "lint", "typecheck", "format", "start", "stop");
    reduce (inputs | select(length > 0) | split("\t")) as $r ({};
      ($r[1]) as $line | ($r[2]) as $key
      | if $r[0] == "E" then fail($line; $key)
        elif $r[0] == "T" then
          if ($key | IN("commands", "surfaces", "environment")) then .[$key] = {}
          elif ($key | test("^surface_commands\\.[a-zA-Z0-9_-]+$"))
          then .surface_commands[$key | split(".")[1]] = {}
          elif ($key | test("^final_checks\\.[a-zA-Z0-9_-]+$"))
          then .final_checks[$key | split(".")[1]] = {}
          else fail($line; "unknown table [\($key)]") end
        else ($r[4] | fromjson) as $v
        | if $key == "schema" then
            if $v == 1 then .schema = 1 else fail($line; "expected schema = 1") end
          elif $key == "languages" then
            if ($v | strings) then .languages = $v else fail($line; "languages needs a list of distinct names") end
          elif ($key | startswith("surfaces.")) then
            if ($v | strings and length > 0 and all(.[]; pathglob))
            then .surfaces[$key | ltrimstr("surfaces.")] = $v
            else fail($line; "\($key) needs distinct repository-relative paths or globs") end
          elif $key == "environment.health" then
            if ($v | text) then .environment.health = $v
            else fail($line; "environment.health needs a nonempty command string") end
          elif $key == "environment.url" then
            if ($v | type == "string" and test("^https?://127[.]0[.]0[.]1:[{]port[}](/[^[:space:][:cntrl:]\\\\]*)?$"))
            then .environment.url = $v else fail($line; "expected a loopback HTTP URL with the {port} placeholder") end
          elif ($key | startswith("commands.")) and ($key | ltrimstr("commands.") | command_name) then
            if ($v | text) then .commands[$key | ltrimstr("commands.")] = $v
            else fail($line; "\($key) needs a nonempty command string") end
          elif ($key | test("^surface_commands\\.[a-zA-Z0-9_-]+\\.(build|test|lint|typecheck|format)$")) then
            if ($v | text) then setpath($key | split("."); $v)
            else fail($line; "\($key) needs a nonempty command string") end
          elif ($key | test("^final_checks\\.[a-zA-Z0-9_-]+\\.(command|verifies)$")) then
            if ($v | text) then setpath($key | split("."); $v)
            else fail($line; "\($key) needs a nonempty string") end
          elif ($key | test("^final_checks\\.[a-zA-Z0-9_-]+\\.requires$")) then
            if ($v | strings) then setpath($key | split("."); $v)
            else fail($line; "\($key) needs a list of distinct prerequisite check commands") end
          elif ($key | test("^final_checks\\.[a-zA-Z0-9_-]+\\.(advisory|reuse)$")) then
            if ($v | type == "boolean") then setpath($key | split("."); $v)
            else fail($line; "\($key) needs true or false") end
          else fail($line; "unknown key \($key)") end
        end)
    | if .schema != 1 then fail(1; "missing schema = 1")
      elif .languages == null then fail(1; "missing languages")
      elif (.surfaces | length) == 0 then fail(1; "define at least one area in [surfaces]")
      elif .commands == null then fail(1; "missing [commands] table")
      elif .environment != null and ([.commands.start, .commands.stop, .environment.health, .environment.url] | any(. == null))
      then fail(1; "environment requires commands.start, commands.stop, environment.health and environment.url")
      elif ((.surface_commands // {} | keys) - (.surfaces | keys) | length) > 0 then fail(1; "surface_commands refers to an undefined surface")
      elif (.final_checks // {} | to_entries | map(select(.value.command == null)) | length) > 0
      then fail(1; "final_checks.\(.final_checks | to_entries | map(select(.value.command == null)) | .[0].key) needs a command")
      else . end' || return 1
}

# bf_profile_run_pin CITY RIG_NAME WORKTREE [RUN] — the profile digest pinned
# on the run that owns WORKTREE (bf.profile_sha256, recorded at dispatch), or
# nothing. The run is named by the worktree's branch: bulletfarm/run-RUN for
# the run (and Manual QA) checkout, bulletfarm/unit-RUN/UNIT for a unit's.
# RUN names it instead for a checkout on no run branch.
bf_profile_run_pin() (
  local city="$1" name="$2" tree="$3" run="${4:-}" ref row
  if [ -z "$run" ]; then
    ref="$(git -C "$tree" symbolic-ref -q HEAD 2>/dev/null)" || exit 0
    case "$ref" in
      refs/heads/bulletfarm/run-*) run="${ref#refs/heads/bulletfarm/run-}" ;;
      refs/heads/bulletfarm/unit-*/*) run="${ref#refs/heads/bulletfarm/unit-}"; run="${run%%/*}" ;;
      *) exit 0 ;;
    esac
  fi
  [[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ ]] || exit 0
  row="$("${GC_BIN:-gc}" --city "$city" --rig "$name" bd show "$run" --json 2>/dev/null)" || exit 0
  printf '%s' "$row" | jq -r --arg run "$run" --arg rig "$name" '
    (if type == "array" then .[0] else . end) // {}
    | select(.id == $run and .issue_type == "convoy" and (.metadata // {})["bf.rig"] == $rig)
    | (.metadata["bf.profile_sha256"] // "") | select(test("^[0-9a-f]{64}$"))' 2>/dev/null
)

# Gate entry point. Only consume confirmed bytes for this rig, from the
# assigned revision of its checkout: the profile confirmed now, or the one
# the worktree's run started with. Approving a changed profile applies to
# new runs; a run in progress keeps the profile pinned at its dispatch.
bf_profile_confirmed_json() (
  { [ "$#" -eq 3 ] || [ "$#" -eq 4 ]; } && [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { bf_err "expected CITY RIG_NAME WORKTREE [RUN]"; exit 2; }
  local approved="$1/.gc/bulletfarm/profiles/$2/confirmed.sha256"
  local f="$3/.bulletfarm/profile.toml" hash pin
  [ -f "$approved" ] && [ -f "$f" ] && [ ! -L "$f" ] && [ ! -L "$3/.bulletfarm" ] || { bf_err "rig profile is unconfirmed"; exit 1; }
  snapshot="$(mktemp "${TMPDIR:-/tmp}/bf-profile.XXXXXX")" || exit 2
  trap 'rm -f "$snapshot"' EXIT
  cp -f "$f" "$snapshot" || exit 2
  hash="$(ruby --disable-gems -rdigest -e 'puts Digest::SHA256.file(ARGV.fetch(0)).hexdigest' "$snapshot")" || exit 2
  if [ "$hash" != "$(cat "$approved")" ]; then
    pin="$(bf_profile_run_pin "$1" "$2" "$3" "${4:-}")"
    if [ -z "$pin" ]; then bf_err "rig profile changed after confirmation"; exit 1; fi
    [ "$hash" = "$pin" ] || {
      bf_err "the worktree's .bulletfarm/profile.toml differs from the profile its run started with (${pin:0:12}); restore that file"
      exit 1
    }
  fi
  bf_profile_json "$snapshot"
)

# bf_profile_installed_json CITY RIG_NAME — the confirmed profile installed in
# the rig checkout. Code Review reads this one: the reviewed change may carry
# an older copy, or edit the file, and neither decides how it is reviewed.
bf_profile_installed_json() (
  [ "$#" -eq 2 ] || { bf_err "expected CITY RIG_NAME"; exit 2; }
  . "$(dirname "${BASH_SOURCE[0]}")/rig-dir.sh"
  dir="$(bf_rig_dir "$1" "$2")" || exit 2
  bf_profile_status "$1" "$2" "$dir" && bf_profile_confirmed_json "$1" "$2" "$dir"
)

# bf_profile_status CITY RIG_NAME RIG_DIR — is the rig's installed profile the
# one the operator confirmed? Exit 0 when it is, 1 with the reason on stderr.
# Preflight asks this; it reads the rig checkout and changes nothing.
bf_profile_status() (
  [ "$#" -eq 3 ] && [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { bf_err "expected CITY RIG_NAME RIG_DIR"; exit 2; }
  local approved="$1/.gc/bulletfarm/profiles/$2/confirmed.sha256" f="$3/.bulletfarm/profile.toml" hash
  [ -f "$approved" ] || { bf_err "rig profile is unconfirmed"; exit 1; }
  [ -f "$f" ] && [ ! -L "$f" ] && [ ! -L "$3/.bulletfarm" ] || { bf_err "the confirmed rig profile is missing from the rig checkout"; exit 1; }
  hash="$(ruby --disable-gems -rdigest -e 'puts Digest::SHA256.file(ARGV.fetch(0)).hexdigest' "$f")" || exit 2
  [ "$hash" = "$(cat "$approved")" ] || { bf_err "rig profile changed after confirmation"; exit 1; }
)

# bf_profile_confirmed_at CITY RIG_NAME RIG_DIR REVISION — does REVISION carry
# the confirmed profile? A run's worktree is checked out at its pinned commit,
# so dispatch asks this before it records a run: the bytes committed there
# are the ones bf_profile_confirmed_json reads later. Exit 0 or 1, as above;
# on success print the digest, which dispatch pins on the run.
bf_profile_confirmed_at() (
  [ "$#" -eq 4 ] && [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] && [[ "$4" =~ ^[a-f0-9]{40}([a-f0-9]{24})?$ ]] ||
    { bf_err "expected CITY RIG_NAME RIG_DIR REVISION"; exit 2; }
  local approved="$1/.gc/bulletfarm/profiles/$2/confirmed.sha256" entry blob hash
  [ -f "$approved" ] || { bf_err "rig profile is unconfirmed"; exit 1; }
  # Only a regular file in a real directory; a symbolic link is never read.
  entry="$(git -C "$3" ls-tree "$4" -- .bulletfarm/profile.toml)" || exit 2
  case "$entry" in
    100644\ blob\ *|100755\ blob\ *) blob="${entry#* blob }"; blob="${blob%%	*}" ;;
    *) bf_err "the confirmed rig profile is not committed on the target branch; commit and push .bulletfarm/profile.toml"; exit 1 ;;
  esac
  hash="$(git -C "$3" cat-file blob "$blob" | ruby --disable-gems -rdigest -e 'puts Digest::SHA256.hexdigest($stdin.binmode.read)')" || exit 2
  [ "$hash" = "$(cat "$approved")" ] ||
    { bf_err "the target branch carries a different rig profile than the one confirmed; commit and push the confirmed .bulletfarm/profile.toml"; exit 1; }
  printf '%s\n' "$hash"
)

# Whole-rig checks when no paths are given, or the checks for changed paths.
bf_profile_checks() {
  [ "$#" -ge 4 ] || { bf_err "expected checks|run-checks|run-install CITY RIG_NAME WORKTREE [PATH ...]"; return 2; }
  local mode="$1" city="$2" name="$3" tree="$4" profile
  shift 4
  profile="$(bf_profile_confirmed_json "$city" "$name" "$tree")" || return
  printf '%s\n' "$profile" | ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-commands.rb" "$mode" "$tree" "$@"
}

# bf_profile_final_checks probe|run CITY RIG_NAME WORKTREE — the confirmed
# profile's final checks ([final_checks.NAME]) for WORKTREE: probe says which
# this host can run, run runs them (lib/final-checks.rb has the exit codes).
bf_profile_final_checks() {
  [ "$#" -eq 4 ] || { bf_err "expected final-checks probe|run CITY RIG_NAME WORKTREE"; return 2; }
  local profile
  profile="$(bf_profile_confirmed_json "$2" "$3" "$4")" || return
  printf '%s\n' "$profile" | ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/final-checks.rb" "$1" "$4" -
}

bf_profile_validate() { bf_profile_json "$@" >/dev/null; }

# bf_profile_city [CITY] — the city whose gates a proposed profile must pass:
# CITY, or the one around an agent's session (lib/city-dir.sh).
bf_profile_city() (
  if [ -n "${1:-}" ]; then printf '%s\n' "$1"; exit; fi
  . "$(dirname "${BASH_SOURCE[0]}")/city-dir.sh"
  bf_city_dir
)

# bf_profile_check_tools PROFILE WORKTREE RECEIPT [CITY] — the programs are
# looked for where gates look for them.
bf_profile_check_tools() {
  local profile city
  [ "$#" -eq 3 ] || [ "$#" -eq 4 ] || { bf_err "expected PROFILE WORKTREE RECEIPT [CITY]"; return 2; }
  profile="$(bf_profile_json "$1")" || return
  city="$(bf_profile_city "${4:-}")" || return 2
  printf '%s\n' "$profile" | PATH="$(bf_gate_path "$city")" \
    ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-tools.rb" "$1" "$2" "$3"
}

# bf_profile_missing_programs CITY RIG_NAME RIG_DIR — the programs the checks of
# the installed profile need and gates do not find, in the environment of a gate.
bf_profile_missing_programs() {
  local profile
  profile="$(bf_profile_json "$3/.bulletfarm/profile.toml")" || return
  bf_gate_sandbox "$1" ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-tools.rb" missing \
    "$1/.gc/bulletfarm/profiles/$2" "$3" "$profile"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in checks|run-checks|run-install) bf_profile_checks "$@"; exit $? ;; esac
  if [ "${1:-}" = final-checks ]; then shift; bf_profile_final_checks "$@"; exit $?; fi
  if [ "${1:-}" = confirmed ]; then shift; bf_profile_confirmed_json "$@"; exit $?; fi
  if [ "${1:-}" = installed ]; then shift; bf_profile_installed_json "$@"; exit $?; fi
  if [ "${1:-}" = confirmed-at ]; then shift; bf_profile_confirmed_at "$@"; exit $?; fi
  if [ "${1:-}" = verify ]; then
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || { bf_err "expected verify PROFILE WORKTREE REPORT [CITY]"; exit 2; }
    city="$(bf_profile_city "${5:-}")" || exit 2
    exec ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-verify.rb" "$2" "$3" "$4" "$city"
  fi
  if [ "${1:-}" = tools ]; then shift; bf_profile_check_tools "$@"; exit $?; fi
  [ "$#" -eq 2 ] || { bf_err "usage: bash lib/profile.sh validate|json FILE"; exit 2; }
  case "$1" in
    validate) bf_profile_validate "$2" ;;
    json) bf_profile_json "$2" ;;
    *) bf_err "expected validate or json"; exit 2 ;;
  esac
fi
