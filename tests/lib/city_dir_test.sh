# Contract: lib/city-dir.sh — env override first, then gc's env, then the
# nearest city above $PWD; otherwise a loud failure. Never a silent fallback.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/city-dir.sh"

t_scratch
S="$T_SCRATCH"
mkdir -p "$S/city/.gc" "$S/city/deep/er" "$S/other" "$S/notacity"
: > "$S/city/city.toml"
: > "$S/other/city.toml"

clean_env() { unset BULLETFARM_CITY_DIR GC_CITY_PATH GC_CITY; }

clean_env
t_eq "override wins" "$S/other" "$(cd "$S/city" && BULLETFARM_CITY_DIR="$S/other" bf_city_dir)"
t_eq "override beats gc env" "$S/other" "$(BULLETFARM_CITY_DIR="$S/other" GC_CITY_PATH="$S/city" bf_city_dir)"
t_eq "GC_CITY_PATH" "$S/city" "$(cd / && GC_CITY_PATH="$S/city" bf_city_dir)"
t_eq "GC_CITY" "$S/city" "$(cd / && GC_CITY="$S/city" bf_city_dir)"
t_eq "walk up from a subdirectory" "$S/city" "$(cd "$S/city/deep/er" && bf_city_dir)"

t_status "override without city.toml fails" 1 env BULLETFARM_CITY_DIR="$S/notacity" "$BASH" -c ". '$T_ROOT/lib/city-dir.sh'; cd '$S/city' && bf_city_dir"
t_contains "names the override" "BULLETFARM_CITY_DIR" "$T_OUT"
t_status "missing override dir fails" 1 env BULLETFARM_CITY_DIR="$S/nope" "$BASH" -c ". '$T_ROOT/lib/city-dir.sh'; bf_city_dir"
t_contains "says it does not exist" "does not exist" "$T_OUT"
t_status "nothing found fails loudly" 1 env -u BULLETFARM_CITY_DIR -u GC_CITY_PATH -u GC_CITY "$BASH" -c ". '$T_ROOT/lib/city-dir.sh'; cd '$S/notacity' && bf_city_dir"
t_contains "tells how to fix it" "set BULLETFARM_CITY_DIR" "$T_OUT"
# A city.toml without .gc/ is not a city when walking up.
t_status "walk-up needs .gc" 1 env -u BULLETFARM_CITY_DIR -u GC_CITY_PATH -u GC_CITY "$BASH" -c ". '$T_ROOT/lib/city-dir.sh'; cd '$S/other' && bf_city_dir"

t_done
