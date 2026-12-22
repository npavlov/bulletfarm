# Project profile syntax, normalization, diagnostics and read-only semantics.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/profile.sh"
t_scratch
f="$T_SCRATCH/profile.toml"
example="$T_ROOT/tests/fixtures/profile/example.toml"
t_status "complete example" 0 bf_profile_json "$example"
t_eq "all command keys retained" 7 "$(jq '.commands | length' <<< "$T_OUT")"
t_eq "glob is preserved" 'service/**' "$(jq -r '.surfaces.service[0]' <<< "$T_OUT")"

cat > "$f" <<EOF2
schema = 1
languages = []
[surfaces]
all = [
  "**", # all project files
]
[commands]
test = 'touch "$T_SCRATCH/would-run"'
EOF2
t_status "commands parsed as strings" 0 bf_profile_validate "$f"
t_eq "parsing does not execute commands" no "$([ -e "$T_SCRATCH/would-run" ] && echo yes || echo no)"

bad_profile() {
  local label="$1" change="$2" message="$3"
  sed "$change" "$example" > "$f"
  t_status "$label" 1 bf_profile_validate "$f"
  t_contains "$label diagnostic" "$message" "$T_OUT"
}
bad_profile "schema required" '/^schema =/d' 'missing schema'
bad_profile "future version" 's/schema = 1/schema = 2/' 'expected schema'
bad_profile "typo in table" 's/\[commands\]/[command]/' 'unknown table'
bad_profile "unknown command" 's/typecheck =/types =/' 'unknown key'
bad_profile "empty command" 's|^build =.*|build = "  "|' 'nonempty command'
bad_profile "relative surface only" 's|service/\*\*|/service/**|' 'repository-relative'
bad_profile "no parent traversal" 's|service/\*\*|service/../escape|' 'repository-relative'
bad_profile "empty area" 's|^manual =.*|manual = []|' 'repository-relative'
bad_profile "mandatory commands table" '/^\[commands\]/,$d' 'missing [commands]'
bad_profile "duplicate language" 's/\["Example"\]/["Example", "Example"]/' 'distinct names'
bad_profile "wrong command type" 's|^test =.*|test = false|' 'nonempty command'
cp -f "$example" "$f"
printf '\ntest = "another"\n' >> "$f"
t_status "duplicate fails" 1 bf_profile_json "$f"
t_contains "duplicate line reported" 'is set twice' "$T_OUT"
t_status "unreadable input distinct" 2 bf_profile_json "$T_SCRATCH/absent"
t_status "command entry point" 0 /bin/bash "$T_ROOT/lib/profile.sh" validate "$example"
rig="$T_SCRATCH/rig"
git init -q "$rig"
printf 'run the build script\n' > "$rig/BUILDING.md"
git -C "$rig" add BUILDING.md
cat > "$f" <<EOF
schema = 1
languages = []
[surfaces]
docs = ["*"]
[commands]
test = "touch ./executed"
EOF
receipt="$T_SCRATCH/receipt.json"
jq -n --arg path "$f" '{receipt:"bulletfarm/scout/v1",status:"done",profile_path:$path,
  left_out:[{command:"./scan --upload",source:"BUILDING.md",reason:"Needs a CI credential"}],
  evidence:{test:{source:"BUILDING.md",reason:"Documented local check",programs:["touch"]}}}' > "$receipt"
# The programs are looked for on the PATH of the city's gates.
export BULLETFARM_CITY_DIR="$T_SCRATCH/city"
mkdir -p "$BULLETFARM_CITY_DIR/.gc" && : > "$BULLETFARM_CITY_DIR/city.toml"
t_status "scout command and tracked evidence" 0 bf_profile_check_tools "$f" "$rig" "$receipt"
t_eq "evidence check leaves executable unrun" no "$([ -e "$rig/executed" ] && echo yes || echo no)"
left() { jq "$1" "$receipt" > "$receipt.left"; bf_profile_check_tools "$f" "$rig" "$receipt.left"; }
t_status "a CI command left out needs no mention only when none is" 0 left '.left_out = []'
t_status "the receipt says what it left out of the CI" 1 left 'del(.left_out)'
t_contains "missing list diagnosed" 'left_out' "$T_OUT"
t_status "each with a reason" 1 left '.left_out[0].reason = " "'
t_status "and a tracked source" 1 left '.left_out[0].source = "ci.yml"'
t_status "a proposed command is not left out" 1 left '.left_out[0].command = "touch ./executed"'
sed 's/touch .\/executed/missing-profile-utility run/' "$f" > "$f.next" && mv -f "$f.next" "$f"
t_status "undisclosed missing executable" 1 bf_profile_check_tools "$f" "$rig" "$receipt"
t_contains "absent name diagnosed" missing-profile-utility "$T_OUT"
git -C "$rig" rm --cached -q BUILDING.md
t_status "command evidence must be tracked" 1 bf_profile_check_tools "$f" "$rig" "$receipt"
t_done
