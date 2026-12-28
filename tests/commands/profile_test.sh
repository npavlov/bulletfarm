. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/profile.sh"
t_scratch
r="$T_SCRATCH/rig"; c="$T_SCRATCH/city"
git init -q "$r"
printf 'source\n' > "$r/seed"; git -C "$r" add seed
git -C "$r" -c user.name=Example -c user.email=dev@example.org commit -qm seed
"$T_ROOT/city/create.sh" --render-only --city "$c" --rig-path "$r" --rig-name widget >/dev/null
unset GC_BIN GC_CITY GC_RIG GC_RIG_ROOT BULLETFARM_RIG_DIR BULLETFARM_RIG
cli() { "$T_ROOT/bin/bulletfarm" --city "$c" --rig widget profile "$@"; }
# The report alone: a failing check also explains itself on stderr.
cli_json() { cli "$@" 2>/dev/null; }
t_status "initial profile" 0 cli show --json
t_eq "initial state" 'initial draft' "$(jq -r '.state' <<< "$T_OUT")"
t_status "draft not confirmed" 1 bf_profile_confirmed_json "$c" widget "$r"
p="$T_SCRATCH/suggestion"
cat > "$p" <<'PROFILE'
schema = 1
languages = ["Text"]
[surfaces]
root = ["**"]
[commands]
test = "test -f seed"
PROFILE
t_status "import edited draft" 0 cli edit --file "$p"
t_status "reject untested draft" 1 cli approve
# The operator's verification gives gates the folders of the operator's shell.
mkdir -p "$T_SCRATCH/tools"
t_status "verify draft" 0 env PATH="$T_SCRATCH/tools:$PATH" "$T_ROOT/bin/bulletfarm" --city "$c" --rig widget profile verify
t_contains "gates look there from now on" "$T_SCRATCH/tools:" "$(cat "$c/.gc/bulletfarm/gate-path")"
t_status "a verification from another shell" 0 cli_json verify --json
t_contains "takes no folder away" ":$T_SCRATCH/tools" "$(cat "$c/.gc/bulletfarm/gate-path")"
t_eq "verification JSON" true "$(jq '.passed' <<< "$T_OUT")"
t_status "approve draft" 0 cli approve
t_status "confirmed profile" 0 bf_profile_confirmed_json "$c" widget "$r"
t_status "show approved state" 0 cli show --json
t_eq "confirmed state" confirmed "$(jq -r '.state' <<< "$T_OUT")"
printf '\n' >> "$r/.bulletfarm/profile.toml"
t_status "unapproved edit rejected" 1 bf_profile_confirmed_json "$c" widget "$r"
t_status "changed bytes cannot be approved with stale check" 1 cli approve
sed 's/test -f seed/false/' "$p" > "$T_SCRATCH/bad"
t_status "failed candidate editable" 0 cli edit --file "$T_SCRATCH/bad"
t_status "failed verification reported" 1 cli_json verify --json
t_eq "failed report" false "$(jq '.passed' <<< "$T_OUT")"
t_status "failed draft cannot be confirmed" 1 cli approve
sed 's/test -f seed/touch artifact/' "$p" > "$T_SCRATCH/dirty"
t_status "dirtying candidate editable" 0 cli edit --file "$T_SCRATCH/dirty"
t_status "command leaving changes fails verification" 1 cli_json verify --json
t_eq "changed paths reported" '["artifact"] ["artifact"]' "$(jq -c '.commands[0].dirty' <<< "$T_OUT") $(jq -c '.dirty' <<< "$T_OUT")"
t_status "show names the changes" 0 cli show
t_contains "show explains the failure" 'test left changes in the worktree: artifact' "$T_OUT"
t_status "dirtying draft cannot be confirmed" 1 cli approve

# The panel and MCP read one JSON document: the draft, the confirmed
# profile, the matching report and the last verification's log.
t_status "show state for the panel" 0 cli_json show --json
t_eq "draft beside the confirmed profile" 'draft draft true ["Text"]' \
  "$(jq -r '[.state, .source, (.confirmed.profile_sha256 != .profile_sha256), (.parsed.languages|tojson)]|join(" ")' <<< "$T_OUT")"
t_eq "rig commit for approval" "$(git -C "$r" rev-parse HEAD)" "$(jq -r .rig_revision <<< "$T_OUT")"
t_contains "log names each command" 'profile verification: running test: touch artifact' "$(jq -r .verification_run.log <<< "$T_OUT")"
shown="$(jq -r .profile_sha256 <<< "$T_OUT")"
printf 'schema = 1\nunknown = 2\n' > "$T_SCRATCH/invalid"
t_status "invalid edit refused" 1 cli edit --file "$T_SCRATCH/invalid"
t_contains "reason without the scratch path" 'profile: invalid profile: line 2: unknown key unknown' "$T_OUT"
t_status "edit of the displayed profile" 0 cli_json edit --file "$p" --if-sha256 "$shown" --json
t_eq "edit returns the new state" "Saved draft. Run bulletfarm profile verify to check it. $(shasum -a 256 "$p" | cut -d' ' -f1)" \
  "$(jq -r '.message + " " + .profile_sha256' <<< "$T_OUT")"
t_status "stale edit refused" 1 cli edit --file "$T_SCRATCH/dirty" --if-sha256 "$shown"
t_contains "stale edit explained" 'changed since it was displayed' "$T_OUT"
sed 's/test -f seed/sleep 1 \&\& test -f seed/' "$p" > "$T_SCRATCH/slow"
t_status "slow draft saved" 0 cli edit --file "$T_SCRATCH/slow"
t_status "background verification starts" 0 cli_json verify --background --json
t_eq "returns at once while running" true "$(jq '.verification_run.running' <<< "$T_OUT")"
t_status "one verification at a time" 1 cli verify --background
t_contains "second verification refused" 'a verification is already running' "$T_OUT"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [ "$(cli_json show --json | jq '.verification_run.running')" = false ] && break
  sleep 0.5
done
t_status "finished verification" 0 cli_json show --json
t_eq "report and log of the background run" 'true false' "$(jq -r '[.verification.passed, .verification_run.running]|join(" ")' <<< "$T_OUT")"
t_contains "log ends with the result" 'profile verification: passed' "$(jq -r .verification_run.log <<< "$T_OUT")"
slow="$(jq -r .profile_sha256 <<< "$T_OUT")"
t_status "approval of other bytes refused" 1 cli approve --if-sha256 "$shown"
t_status "approval of the displayed bytes" 0 cli_json approve --if-sha256 "$slow" --json
t_eq "approved state" "confirmed $slow" "$(jq -r '.state + " " + .confirmed.profile_sha256' <<< "$T_OUT")"

# A path of this machine in a command works here, and is published with the
# committed file: every surface says so, and nothing is refused.
home="$T_SCRATCH/home"; tool="$home/tools/widget-gen"
mkdir -p "$home/tools"; printf '#!/bin/sh\n' > "$tool"; chmod +x "$tool"
own() { env HOME="$home" "$T_ROOT/bin/bulletfarm" --city "$c" --rig widget profile "$@"; }
t_eq "no such path, no warning" '[]' "$(cli_json show --json | jq -c .local_paths)"
sed "s|test -f seed|$tool --check|" "$p" > "$T_SCRATCH/local"
t_status "a draft with such a path is saved" 0 own edit --file "$T_SCRATCH/local"
t_status "and passes verification" 0 own verify
warning="profile: warning: test names $tool, a path of this machine."
t_contains "which warns of it" "$warning" "$T_OUT"
t_contains "and says what to write instead" "Name the program alone and run bulletfarm profile verify" "$T_OUT"
t_status "show" 0 own show
t_contains "warns" "$warning" "$T_OUT"
t_status "the panel and MCP read it" 0 own show --json
t_eq "with the command" "[{\"name\":\"test\",\"command\":\"$tool --check\",\"path\":\"$tool\"}]" "$(jq -c .local_paths <<< "$T_OUT")"
t_status "approval" 0 own approve
t_contains "warns and confirms" "$warning" "$T_OUT"
t_eq "the profile" confirmed "$(cli_json show --json | jq -r .state)"

cat > "$T_SCRATCH/gc" <<'FAKE'
#!/bin/bash
case " $* " in
  *" bd --rig widget create "*) printf 'create\n' >> "$SCOUT_LOG"; printf 'wd-scout\n' ;;
  *" bd --rig widget show wd-scout "*) printf '[{"id":"wd-scout","status":"open"}]\n' ;;
  *" sling widget/bulletfarm.scout wd-scout "*) printf 'route\n' >> "$SCOUT_LOG" ;;
  *) exit 1 ;;
esac
FAKE
chmod +x "$T_SCRATCH/gc"
export SCOUT_LOG="$T_SCRATCH/scout.log" GC_BIN="$T_SCRATCH/gc"
t_status "dispatch scout" 0 cli discover
t_status "repeat reuses pending scout" 0 cli discover
t_eq "one bead routed once" "$(printf 'create\nroute')" "$(cat "$SCOUT_LOG")"
area="$c/.gc/bulletfarm/profiles/widget"
t_eq "scout has an isolated checkout" yes "$([ -f "$area/inspection/seed" ] && echo yes)"
# What the scout left out of the CI is shown with its proposal.
t_status "no receipt, nothing claimed" 0 cli_json show --json
t_eq "left out unknown before the receipt" null "$(jq -c '.discovery.left_out' <<< "$T_OUT")"
t_eq "and nothing said" null "$(jq -c '.discovery.summary' <<< "$T_OUT")"
job="$area/$(jq -r .run_id "$area/scout.json")"
jq -n '{status: "done", summary: "TESTS ALREADY FAIL on abc123: make test.", left_out: [{command: "make image-scan", source: ".github/workflows/ci.yml", reason: "Scans the published image"}]}' > "$job/receipt.json"
t_status "show the proposal" 0 cli show
t_contains "says what the scout found" 'The scout says: TESTS ALREADY FAIL on abc123: make test.' "$T_OUT"
t_contains "names the command, source and reason" 'Left out: make image-scan (.github/workflows/ci.yml): Scans the published image' "$T_OUT"
t_eq "the panel reads the same" 'make image-scan TESTS ALREADY FAIL on abc123: make test.' "$(cli_json show --json | jq -r '.discovery | "\(.left_out[0].command) \(.summary)"')"
jq -n '{status: "blocked", summary: "", blocked_reason: "No Go toolchain"}' > "$job/receipt.json"
t_eq "a blocked scout says why" 'No Go toolchain' "$(cli_json show --json | jq -r '.discovery.summary')"
t_done
