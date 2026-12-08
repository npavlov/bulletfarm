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
t_status "verify draft" 0 cli verify --json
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
t_done
