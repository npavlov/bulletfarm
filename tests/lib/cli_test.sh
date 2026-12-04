# Contract: lib/cli.sh — the argument convention every verb follows (--city,
# --rig, --json, --help anywhere before "--"; the rest kept in order) and the
# JSON string helpers.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/cli.sh"

t_scratch
S="$T_SCRATCH"
mkdir -p "$S/rig"

reset() { unset BULLETFARM_CITY_DIR BULLETFARM_RIG BULLETFARM_RIG_DIR; }
args() { [ "${#BF_ARGS[@]}" -eq 0 ] || printf '%s|' "${BF_ARGS[@]}"; }

reset
bf_cli_parse
t_eq "no args: json" "0" "$BF_JSON"
t_eq "no args: help" "0" "$BF_HELP"
t_eq "no args: none left" "" "$(args)"

# The shape gc forwards: global flags first.
reset
bf_cli_parse --city /tmp/c --rig widget one "two words"
t_eq "city exported" "/tmp/c" "$BULLETFARM_CITY_DIR"
t_eq "rig exported" "widget" "$BULLETFARM_RIG"
t_eq "rest in order" "one|two words|" "$(args)"
t_eq "exported to children" "/tmp/c widget" "$(sh -c 'echo "$BULLETFARM_CITY_DIR $BULLETFARM_RIG"')"

reset
bf_cli_parse one --json --city=/tmp/d -h --rig=gadget two
t_eq "json anywhere" "1" "$BF_JSON"
t_eq "help anywhere" "1" "$BF_HELP"
t_eq "city= form" "/tmp/d" "$BULLETFARM_CITY_DIR"
t_eq "rig= form" "gadget" "$BULLETFARM_RIG"
t_eq "flags removed" "one|two|" "$(args)"

reset
bf_cli_parse a -- --json --city x
t_eq "after --: no json" "0" "$BF_JSON"
t_eq "after --: verbatim, -- dropped" "a|--json|--city|x|" "$(args)"
t_eq "after --: no city" "" "${BULLETFARM_CITY_DIR:-}"

# --rig with a path is a directory; a flag beats the environment.
reset
BULLETFARM_RIG=old
bf_cli_parse --rig "$S/rig"
t_eq "rig path made absolute" "$S/rig" "$BULLETFARM_RIG_DIR"
t_eq "rig name dropped" "" "${BULLETFARM_RIG:-}"
(cd "$S/rig" && bf_cli_parse --rig . && printf '%s\n' "$BULLETFARM_RIG_DIR") > "$S/out"
t_eq "--rig ." "$S/rig" "$(cat "$S/out")"
reset
BULLETFARM_RIG_DIR="$S/rig"
bf_cli_parse --rig widget
t_eq "rig dir dropped for a name" "" "${BULLETFARM_RIG_DIR:-}"

reset
t_status "missing city value" 2 bf_cli_parse --city
t_contains "says what is missing" "--city needs a directory" "$T_OUT"
t_status "city value is a flag" 2 bf_cli_parse --city --json
t_status "missing rig value" 2 bf_cli_parse --rig
t_status "rig dir does not exist" 2 bf_cli_parse --rig "$S/nowhere"
t_contains "names the dir" "$S/nowhere" "$T_OUT"

# JSON helpers.
t_eq "plain string" '"abc"' "$(bf_json_str abc)"
t_eq "empty string" '""' "$(bf_json_str '')"
t_eq "escapes" '"a\"b\\c\td\ne"' "$(bf_json_str "$(printf 'a"b\\c\td\ne')")"
t_eq "true" "true" "$(bf_json_bool 1)"
t_eq "false" "false" "$(bf_json_bool 0)"

t_done
