# shellcheck shell=bash
# Read a rig's .bulletfarm/profile.toml. See docs/profile.md.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
. "$(dirname "${BASH_SOURCE[0]}")/toml.sh"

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
    def command_name: IN("build", "test", "lint", "typecheck", "format", "start", "stop");
    reduce (inputs | select(length > 0) | split("\t")) as $r ({};
      ($r[1]) as $line | ($r[2]) as $key
      | if $r[0] == "E" then fail($line; $key)
        elif $r[0] == "T" then
          if ($key | IN("commands", "surfaces", "environment")) then .[$key] = {}
          elif ($key | test("^surface_commands\\.[a-zA-Z0-9_-]+$"))
          then .surface_commands[$key | split(".")[1]] = {}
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
          else fail($line; "unknown key \($key)") end
        end)
    | if .schema != 1 then fail(1; "missing schema = 1")
      elif .languages == null then fail(1; "missing languages")
      elif (.surfaces | length) == 0 then fail(1; "define at least one area in [surfaces]")
      elif .commands == null then fail(1; "missing [commands] table")
      elif .environment != null and ([.commands.start, .commands.stop, .environment.health, .environment.url] | any(. == null))
      then fail(1; "environment requires commands.start, commands.stop, environment.health and environment.url")
      elif ((.surface_commands // {} | keys) - (.surfaces | keys) | length) > 0 then fail(1; "surface_commands refers to an undefined surface")
      else . end' || return 1
}

# Gate entry point. Only consume the bytes confirmed for this rig, from
# the assigned revision of its checkout.
bf_profile_confirmed_json() (
  [ "$#" -eq 3 ] && [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { bf_err "expected CITY RIG_NAME WORKTREE"; exit 2; }
  local approved="$1/.gc/bulletfarm/profiles/$2/confirmed.sha256"
  local f="$3/.bulletfarm/profile.toml" hash
  [ -f "$approved" ] && [ -f "$f" ] && [ ! -L "$f" ] && [ ! -L "$3/.bulletfarm" ] || { bf_err "rig profile is unconfirmed"; exit 1; }
  snapshot="$(mktemp "${TMPDIR:-/tmp}/bf-profile.XXXXXX")" || exit 2
  trap 'rm -f "$snapshot"' EXIT
  cp -f "$f" "$snapshot" || exit 2
  hash="$(ruby --disable-gems -rdigest -e 'puts Digest::SHA256.file(ARGV.fetch(0)).hexdigest' "$snapshot")" || exit 2
  [ "$hash" = "$(cat "$approved")" ] || { bf_err "rig profile changed after confirmation"; exit 1; }
  bf_profile_json "$snapshot"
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
# are the ones bf_profile_confirmed_json reads later. Exit 0 or 1, as above.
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
)

# Whole-rig checks when no paths are given, or the checks for changed paths.
bf_profile_checks() {
  [ "$#" -ge 4 ] || { bf_err "expected checks|run-checks CITY RIG_NAME WORKTREE [PATH ...]"; return 2; }
  local mode="$1" city="$2" name="$3" tree="$4" profile
  shift 4
  profile="$(bf_profile_confirmed_json "$city" "$name" "$tree")" || return
  printf '%s\n' "$profile" | ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-commands.rb" "$mode" "$tree" "$@"
}

bf_profile_validate() { bf_profile_json "$@" >/dev/null; }

# bf_profile_check_tools PROFILE WORKTREE RECEIPT
bf_profile_check_tools() {
  local profile
  [ "$#" -eq 3 ] || { bf_err "expected PROFILE WORKTREE RECEIPT"; return 2; }
  profile="$(bf_profile_json "$1")" || return
  printf '%s\n' "$profile" | ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-tools.rb" "$@"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in checks|run-checks) bf_profile_checks "$@"; exit $? ;; esac
  if [ "${1:-}" = confirmed ]; then shift; bf_profile_confirmed_json "$@"; exit $?; fi
  if [ "${1:-}" = confirmed-at ]; then shift; bf_profile_confirmed_at "$@"; exit $?; fi
  if [ "${1:-}" = verify ]; then
    [ "$#" -eq 4 ] || { bf_err "expected verify PROFILE WORKTREE REPORT"; exit 2; }
    exec ruby --disable-gems "$(dirname "${BASH_SOURCE[0]}")/profile-verify.rb" "$2" "$3" "$4"
  fi
  if [ "${1:-}" = tools ]; then shift; bf_profile_check_tools "$@"; exit $?; fi
  [ "$#" -eq 2 ] || { bf_err "usage: bash lib/profile.sh validate|json FILE"; exit 2; }
  case "$1" in
    validate) bf_profile_validate "$2" ;;
    json) bf_profile_json "$2" ;;
    *) bf_err "expected validate or json"; exit 2 ;;
  esac
fi
