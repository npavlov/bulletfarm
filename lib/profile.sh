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
          if ($key | IN("commands", "surfaces")) then .[$key] = {}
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
          elif ($key | startswith("commands.")) and ($key | ltrimstr("commands.") | command_name) then
            if ($v | text) then .commands[$key | ltrimstr("commands.")] = $v
            else fail($line; "\($key) needs a nonempty command string") end
          else fail($line; "unknown key \($key)") end
        end)
    | if .schema != 1 then fail(1; "missing schema = 1")
      elif .languages == null then fail(1; "missing languages")
      elif (.surfaces | length) == 0 then fail(1; "define at least one area in [surfaces]")
      elif .commands == null then fail(1; "missing [commands] table")
      else . end' || return 1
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
