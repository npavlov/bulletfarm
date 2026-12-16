# Contract: bin/bulletfarm — discovers verbs in commands/, lists them, shows a
# verb's help.md, rejects unknown verbs with suggestions, passes --city, --rig
# and --json on the way gc does, and passes the verb's exit code through.
# The verbs here are fakes in a scratch pack, so nothing real runs.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
P="$S/pack"

# --- a scratch pack: the real CLI and libraries, fake verbs ---------------------
mkdir -p "$P/bin" "$P/lib" "$P/commands"
cp -f "$T_ROOT/bin/bulletfarm" "$P/bin/bulletfarm"
cp -f "$T_ROOT/lib/"*.sh "$P/lib/"
cp -f "$T_ROOT/pack.toml" "$P/pack.toml"

# status: a read verb that reports what it was given, through lib/cli.sh.
mkdir -p "$P/commands/status"
cat > "$P/commands/status/command.toml" <<'EOF'
description = "Show the \"runs\" of the rig"

[bulletfarm]
json = true
EOF
printf 'Show the runs of the rig.\n\nMore words.\n' > "$P/commands/status/help.md"
cat > "$P/commands/status/run.sh" <<'EOF'
#!/usr/bin/env bash
. "$GC_PACK_DIR/lib/cli.sh"
bf_cli_parse "$@" || exit 2
echo "json=$BF_JSON help=$BF_HELP"
echo "args=${BF_ARGS[*]+${BF_ARGS[*]}}"
echo "city=${BULLETFARM_CITY_DIR:-}"
echo "rig=${BULLETFARM_RIG:-}"
echo "rigdir=${BULLETFARM_RIG_DIR:-}"
echo "pack=$GC_PACK_DIR"
exit "${FAKE_RC:-0}"
EOF
# start: no JSON; description only in help.md.
mkdir -p "$P/commands/start"
printf '# no description here\n' > "$P/commands/start/command.toml"
printf '\nStart the environment for a run.\n\nDetails.\n' > "$P/commands/start/help.md"
printf '#!/usr/bin/env bash\necho started\n' > "$P/commands/start/run.sh"
# stop: plain.
mkdir -p "$P/commands/stop"
printf 'description = "Stop the environment"\n' > "$P/commands/stop/command.toml"
printf '#!/usr/bin/env bash\necho stopped\n' > "$P/commands/stop/run.sh"
# half-made: no run.sh, so not a verb.
mkdir -p "$P/commands/draft"
printf 'description = "Not ready"\n' > "$P/commands/draft/command.toml"

mkdir -p "$S/city" "$S/rig"

bf() { env -u BULLETFARM_CITY_DIR -u BULLETFARM_RIG -u BULLETFARM_RIG_DIR "$BASH" "$P/bin/bulletfarm" "$@"; }

# --- the list of verbs ---------------------------------------------------------------
t_status "--help" 0 bf --help
t_contains "lists status with its description" "  status  Show the \"runs\" of the rig [json]" "$T_OUT"
t_contains "description falls back to help.md" "  start   Start the environment for a run." "$T_OUT"
t_contains "lists stop" "  stop    Stop the environment" "$T_OUT"
t_not_contains "a directory without run.sh is no verb" "draft" "$T_OUT"
t_contains "documents exit codes" "2 could not run" "$T_OUT"
t_status "help, as a verb" 0 bf help
t_contains "same list" "  stop    Stop the environment" "$T_OUT"
t_status "--help --json" 0 bf --help --json
t_eq "verb list as JSON" \
  '{"verbs":[{"name":"start","description":"Start the environment for a run.","json":false},{"name":"status","description":"Show the \"runs\" of the rig","json":true},{"name":"stop","description":"Stop the environment","json":false}]}' \
  "$T_OUT"
t_status "no verb is a usage error" 2 bf
t_contains "no verb shows the list" "Verbs:" "$T_OUT"

# --- the version: pack.toml's, and which pack answers --------------------------------
v="$(sed -n 's/^version = "\(.*\)"/\1/p' "$T_ROOT/pack.toml")"
t_status "--version" 0 bf --version
t_eq "version and pack directory" "bulletfarm $v ($P)" "$T_OUT"
t_status "--version --json" 0 bf --version --json
t_eq "version as JSON" "{\"version\":\"$v\",\"pack\":\"$P\"}" "$T_OUT"
t_status "--version takes no verb" 2 bf --version status
t_contains "the version is documented" "--version" "$(bf --help)"

# --- a verb's help --------------------------------------------------------------------
t_status "verb --help" 0 bf status --help
t_contains "shows help.md" "More words." "$T_OUT"
t_contains "shows usage with --json" "bulletfarm [--city DIR] [--rig NAME|PATH] status [args...] [--json]" "$T_OUT"
t_not_contains "help does not run the verb" "json=" "$T_OUT"
t_status "help VERB" 0 bf help start
t_contains "help start" "Start the environment for a run." "$T_OUT"
t_not_contains "no --json for start" "[--json]" "$T_OUT"
t_status "verb without help.md" 0 bf stop -h
t_contains "falls back to the description" "Stop the environment" "$T_OUT"

# --- unknown verbs ------------------------------------------------------------------------
t_status "typo" 2 bf statsu
t_contains "names the verb" "bulletfarm: unknown verb 'statsu'" "$T_OUT"
t_contains "suggests by edit distance" "Did you mean: status?" "$T_OUT"
t_status "prefix" 2 bf st
t_contains "suggests by prefix" "Did you mean: start, status, stop?" "$T_OUT"
t_status "nothing close" 2 bf zebra
t_not_contains "no suggestion" "Did you mean" "$T_OUT"
t_contains "points at --help" "Run 'bulletfarm --help'" "$T_OUT"
t_status "not a verb name" 2 bf ../status
t_status "half-made verb" 2 bf draft
t_status "unknown global flag" 2 bf --verbose status
t_contains "names the flag" "unknown flag before the verb: --verbose" "$T_OUT"

# --- dispatch ---------------------------------------------------------------------------------
t_status "global flags" 0 bf --city "$S/city" --rig widget status one two
t_contains "verb args" "args=one two" "$T_OUT"
t_contains "city passed" "city=$S/city" "$T_OUT"
t_contains "rig passed" "rig=widget" "$T_OUT"
t_contains "no JSON by default" "json=0" "$T_OUT"
t_contains "pack is the CLI's own" "pack=$P" "$T_OUT"

t_status "flags after the verb, = form" 0 bf status --city="$S/city" one --rig=widget
t_contains "city= after the verb" "city=$S/city" "$T_OUT"
t_contains "rig= after the verb" "rig=widget" "$T_OUT"
t_contains "args kept in order" "args=one" "$T_OUT"

t_status "--rig as a path" 0 bf --rig "$S/rig" status
t_contains "rig dir is absolute" "rigdir=$S/rig" "$T_OUT"
t_contains "no rig name" "rig=
" "$T_OUT"
t_status "--rig name beats the env dir" 0 env BULLETFARM_RIG_DIR="$S/rig" "$BASH" "$P/bin/bulletfarm" --rig widget status
t_contains "env dir dropped" "rigdir=
" "$T_OUT"
t_status "--rig to a missing directory" 2 bf --rig "$S/nowhere" status
t_status "--city without a value" 2 bf --city

t_status "--json before the verb" 0 bf --json status
t_contains "json on" "json=1" "$T_OUT"
t_status "--json after the verb" 0 bf status --json
t_contains "json on after" "json=1" "$T_OUT"
t_status "--json on a verb without JSON" 2 bf start --json
t_contains "says so" "'start' has no JSON output" "$T_OUT"
t_not_contains "start did not run" "started" "$T_OUT"
t_status "after --, flags are arguments" 0 bf status -- --json --help
t_contains "verbatim" "args=--json --help" "$T_OUT"
t_contains "not JSON" "json=0" "$T_OUT"

t_status "exit 1 passes through" 1 env FAKE_RC=1 "$BASH" "$P/bin/bulletfarm" status
t_status "exit 2 passes through" 2 env FAKE_RC=2 "$BASH" "$P/bin/bulletfarm" status
t_status "dependency errors map to could not run" 2 env FAKE_RC=75 "$BASH" "$P/bin/bulletfarm" status
t_contains "dependency diagnosis" "helper exited 75" "$T_OUT"
t_status "interrupt remains an interrupt" 130 env FAKE_RC=130 "$BASH" "$P/bin/bulletfarm" status
t_status "a foreign GC_PACK_DIR is replaced" 0 env GC_PACK_DIR="$S/city" "$BASH" "$P/bin/bulletfarm" status
t_contains "own pack" "pack=$P" "$T_OUT"

# Run through a symlink, as an install on PATH would.
mkdir -p "$S/path"
ln -s "$P/bin/bulletfarm" "$S/path/bulletfarm"
t_status "through a symlink" 0 "$BASH" "$S/path/bulletfarm" stop
t_eq "symlink finds the pack" "stopped" "$T_OUT"

# --- the real pack ----------------------------------------------------------------------------
t_status "real --help" 0 "$BASH" "$T_ROOT/bin/bulletfarm" --help
for d in "$T_ROOT"/commands/*/; do
  v="$(basename "$d")"
  t_eq "commands/$v has run.sh" "yes" "$([ -f "$d/run.sh" ] && echo yes)"
  t_eq "commands/$v has help.md" "yes" "$([ -f "$d/help.md" ] && echo yes)"
  t_contains "real list has $v" "  $v " "$T_OUT"
done
t_contains "preflight is a JSON verb" "[json]" "$(printf '%s\n' "$T_OUT" | grep '^  preflight ')"

# (tests/pack/layout_test.sh parses bin/bulletfarm and scans it for bash 4+.)
t_eq "bin/bulletfarm is executable" "yes" "$([ -x "$T_ROOT/bin/bulletfarm" ] && echo yes)"

t_done
