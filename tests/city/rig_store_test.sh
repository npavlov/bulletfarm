# Contract: setup never changes what a rig's git repository tracks (bf-upa).
# gc keeps the rig's bead store in <rig>/.beads and rewrites its files, and the
# bd init behind `gc rig add` commits .beads/ unless git ignores it. So:
#   - create.sh (also --render-only), init and rig add refuse a rig that tracks
#     .beads/, and the pack's own repository, before writing anything;
#   - otherwise setup ignores <rig>/.beads/ in .git/info/exclude, bd init's
#     commit cannot happen, and only the rig's .gitignore is left modified;
#   - preflight fails a bound rig that tracks .beads/.
# gc and bd are stubs; BF_TEST_PIPELINE_LIVE=1 adds a run with the real ones.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
CREATE="$T_ROOT/city/create.sh"
GIT_ID=(-c user.name=Fixture -c user.email=fixture@example.invalid)
unset BULLETFARM_CITY_DIR BULLETFARM_RIG BULLETFARM_RIG_DIR GC_CITY GC_CITY_PATH GC_PACK_DIR BULLETFARM_INIT_YES

# state DIR — everything git knows about a checkout: HEAD, status, the content
# of tracked files and the local excludes.
state() {
  git -C "$1" rev-parse -q --verify HEAD
  git -C "$1" status --porcelain=v1 --untracked-files=all
  git -C "$1" diff HEAD --binary
  git -C "$1" diff --cached --binary
}

# A gc stand-in. `rig add` behaves like gc 1.5.1 with bd 1.3.4: it creates the
# store, appends to .gitignore, then stages .beads/ and .gitignore and commits
# them when staging succeeds (BF_STUB_FORCE=1 stages with -f, as if git did not
# ignore the store). Every call is logged.
mkdir -p "$S/bin"
cat > "$S/bin/gc" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$BF_STUB_LOG"
[ "$1" = --city ] && { city="$2"; shift 2; }
case "$1 ${2:-}" in
  'version '*) echo 1.5.1 ;;
  'init --file')
    for dir do :; done
    # gc 1.5.1 refuses a directory it initialized before.
    [ ! -f "$dir/.gc/events.jsonl" ] || { echo 'gc init: already initialized' >&2; exit 2; }
    touch "$dir/.gc/events.jsonl"
    mkdir -p "$dir/.beads"; printf 'issue_prefix: hq\n' > "$dir/.beads/config.yaml" ;;
  'rig add')
    [ "${BF_STUB_RIG_FAILS:-0}" = 0 ] || { echo 'gc rig add: no' >&2; exit 1; }
    rig="$3"
    mkdir -p "$rig/.beads"
    printf 'issue_prefix: demo\ngc.endpoint_origin: inherited_city\n' > "$rig/.beads/config.yaml"
    printf '{}\n' > "$rig/.beads/metadata.json"
    printf '\n# Beads / Dolt files (added by bd init)\n.dolt/\n' >> "$rig/.gitignore"
    add=(add); [ "${BF_STUB_FORCE:-0}" = 1 ] && add=(add -f)
    if git -C "$rig" "${add[@]}" .beads/ .gitignore 2>/dev/null; then
      git -C "$rig" -c user.name=bd -c user.email=bd@example.invalid -c core.hooksPath= \
        commit -q --no-verify -m 'bd init: initialize beads issue tracking'
    fi
    printf '\n# Gas City\n.beads/*\n!.beads/identity.toml\n/.gc/\n/.claude/\n/.agents/\n' >> "$rig/.gitignore"
    printf '\n[[rig]]\nname = "%s"\npath = "%s"\n' "$5" "$rig" >> "$city/.gc/site.toml" ;;
esac
exit 0
STUB
printf '#!/bin/sh\necho "bd version 1.3.4"\n' > "$S/bin/bd"
printf '#!/bin/sh\necho Demo\n' > "$S/bin/dolt"
chmod +x "$S/bin/gc" "$S/bin/bd" "$S/bin/dolt"
export BF_STUB_LOG="$S/gc.log" PATH="$S/bin:$PATH"
: > "$BF_STUB_LOG"
create() { "$BASH" "$CREATE" "$@"; }

new_rig() {
  # new_rig DIR — a git repository with one commit and a .gitignore.
  git init -q -b main "$1" || exit 1
  printf 'build/\n' > "$1/.gitignore"
  printf 'widget\n' > "$1/README"
  git -C "$1" add . && git "${GIT_ID[@]}" -C "$1" commit -qm base || exit 1
}

# --- a rig that tracks .beads/ is refused, in every mode, before any write ------
new_rig "$S/tracked"
mkdir -p "$S/tracked/.beads"
printf '# the project uses Beads itself\nissue-prefix: wid\n' > "$S/tracked/.beads/config.yaml"
printf '{"database":"wid"}\n' > "$S/tracked/.beads/metadata.json"
git -C "$S/tracked" add .beads && git "${GIT_ID[@]}" -C "$S/tracked" commit -qm beads || exit 1
before="$(state "$S/tracked")"
exclude="$S/tracked/.git/info/exclude"
exclude_before="$(cat "$exclude" 2>/dev/null)"

t_status "render-only refuses a rig that tracks .beads/" 2 create --render-only --city "$S/c1" --rig-name demo --rig-path "$S/tracked"
t_contains "names the conflict" "the rig tracks .beads/ in git: $S/tracked (2 files" "$T_OUT"
t_contains "says why" "rewrites its config.yaml and metadata.json" "$T_OUT"
t_contains "says how to proceed" "git rm -r --cached .beads" "$T_OUT"
t_eq "no city rendered" no "$([ -e "$S/c1" ] && echo yes || echo no)"
t_status "full setup refuses it too" 2 create --city "$S/c2" --rig-name demo --rig-path "$S/tracked"
t_eq "no city created" no "$([ -e "$S/c2" ] && echo yes || echo no)"
t_eq "gc never ran" "" "$(cat "$BF_STUB_LOG")"
t_status "init refuses it" 2 "$T_ROOT/bin/bulletfarm" init --yes --city "$S/c3" --rig-path "$S/tracked" --repo example/widget
t_contains "init names the conflict" "the rig tracks .beads/ in git" "$T_OUT"
t_eq "init made no city" no "$([ -e "$S/c3" ] && echo yes || echo no)"
t_eq "tracked files, index and HEAD unchanged" "$before" "$(state "$S/tracked")"
t_eq "local excludes unchanged" "$exclude_before" "$(cat "$exclude" 2>/dev/null)"

# Staged but not yet committed counts as tracked.
new_rig "$S/staged"
mkdir -p "$S/staged/.beads"; printf 'x: 1\n' > "$S/staged/.beads/config.yaml"
git -C "$S/staged" add .beads
t_status "a staged .beads/ is refused" 2 create --render-only --city "$S/c4" --rig-name demo --rig-path "$S/staged"

# --- the pack's own repository is refused, whichever worktree or subdirectory ---
mkdir -p "$S/pack"
cp -R "$T_ROOT/city" "$T_ROOT/lib" "$S/pack/"
git init -q -b main "$S/pack" && git -C "$S/pack" add . && git "${GIT_ID[@]}" -C "$S/pack" commit -qm pack || exit 1
git -C "$S/pack" worktree add -q -b side "$S/pack-tree" || exit 1
pack_before="$(state "$S/pack")"
for rig in "$S/pack" "$S/pack-tree" "$S/pack/lib"; do
  t_status "pack checkout refused as rig: $rig" 2 "$BASH" "$S/pack/city/create.sh" --render-only --city "$S/pc" --rig-name demo --rig-path "$rig"
  t_contains "says it is the pack" "the Bullet Farm pack's own repository" "$T_OUT"
done
t_eq "no city rendered for the pack" no "$([ -e "$S/pc" ] && echo yes || echo no)"
t_eq "pack checkout unchanged" "$pack_before" "$(state "$S/pack")"
t_eq "pack has no local exclude entry" "" "$(grep -F '.beads/' "$S/pack/.git/info/exclude" 2>/dev/null)"

# --- a rig without tracked .beads/: the store is ignored locally ----------------
new_rig "$S/rig"
before="$(state "$S/rig")"
t_status "render-only accepts it" 0 create --render-only --city "$S/rc" --rig-name demo --rig-path "$S/rig"
t_eq "render-only leaves the checkout as it was" "$before" "$(state "$S/rig")"
t_contains "store ignored in info/exclude" "/.beads/" "$(cat "$S/rig/.git/info/exclude")"
t_status "rendering twice adds no second entry" 0 create --render-only --city "$S/rc2" --rig-name demo --rig-path "$S/rig"
t_eq "one exclude entry" 1 "$(grep -Fxc '/.beads/' "$S/rig/.git/info/exclude")"

new_rig "$S/full"
head="$(git -C "$S/full" rev-parse HEAD)"
printf 'notes\n' > "$S/full/NOTES"; git -C "$S/full" add NOTES   # the operator's own staged change
t_status "full setup with gc and bd stand-ins" 0 create --city "$S/fc" --rig-name demo --rig-path "$S/full"
t_eq "bd init could not commit: HEAD unchanged" "$head" "$(git -C "$S/full" rev-parse HEAD)"
t_eq "nothing under .beads/ is tracked" "" "$(git -C "$S/full" ls-files -- .beads)"
t_eq "only .gitignore changed, unstaged; the operator's staged file kept" \
  "$(printf ' M .gitignore\nA  NOTES')" "$(git -C "$S/full" status --porcelain=v1 --untracked-files=all)"
t_contains "rig store pinned" "dolt.auto-commit: on" "$(cat "$S/full/.beads/config.yaml")"
# Other checks (harness, forge) fail without their CLIs; only rig-beads matters.
preflight() { env PATH="$S/bin:/usr/bin:/bin" "$BASH" "$T_ROOT/commands/preflight/run.sh" --city "$S/fc" --rig demo "$@" 2>&1; }
t_contains "preflight's rig-beads check passes" '{"name":"rig-beads","ok":true' "$(preflight --json)"

# A setup that stops half-way (bf-1rk.3.19): the city's store is pinned
# already, and the same command, or init, starts the city over.
new_rig "$S/half"
t_status "gc rig add fails" 1 env BF_STUB_RIG_FAILS=1 "$BASH" "$CREATE" --city "$S/hc" --rig-name demo --rig-path "$S/half"
t_contains "setup says how to go on" "the setup of $S/hc stopped half-way; fix what is reported above, then run the same command again" "$T_OUT"
t_contains "the city store is pinned" "dolt.auto-commit: on" "$(cat "$S/hc/.beads/config.yaml")"
printf 'keep = 1\n' > "$S/hc/.gc/bulletfarm.conf"
t_status "the same command finishes it" 0 env BULLETFARM_ALLOW_TEMPORARY=0 "$BASH" "$CREATE" --allow-temporary --city "$S/hc" --rig-name demo --rig-path "$S/half"
t_contains "the rig is bound once" "1" "$(grep -c '^\[\[rig\]\]' "$S/hc/.gc/site.toml")"
t_contains "the rig's settings are kept" "keep = 1" "$(cat "$S/hc/.gc/bulletfarm.conf")"
t_contains "both stores are pinned" "dolt.auto-commit: on" "$(cat "$S/hc/.beads/config.yaml")"
t_status "a finished city is refused again" 2 create --city "$S/hc" --rig-name demo --rig-path "$S/half"
new_rig "$S/half2"
t_status "another unfinished city" 1 env BF_STUB_RIG_FAILS=1 "$BASH" "$CREATE" --city "$S/hc2" --rig-name demo --rig-path "$S/half2"
( . "$T_ROOT/lib/rig-setup.sh"; bf_register_rig "$S/hc2" demo "$S/half2" main ) >/dev/null 2>&1
t_status "a rig bound by rig add finishes it: setup never starts it over" 2 create --city "$S/hc2" --rig-name demo --rig-path "$S/half2"

new_rig "$S/half3"
t_status "a third" 1 env BF_STUB_RIG_FAILS=1 "$BASH" "$CREATE" --city "$S/hc3" --rig-name demo --rig-path "$S/half3"
touch "$S/hc3/.gc/controller.lock"
t_status "a city that was started is never started over" 2 create --city "$S/hc3" --rig-name demo --rig-path "$S/half3"
t_eq "and keeps its store" yes "$([ -f "$S/hc3/.beads/config.yaml" ] && echo yes)"

# A rig with no commits (bf-cd0): bd init stages .gitignore, gc then appends to
# it, and there is no HEAD to reset to. Setup still leaves no index entry of its
# own, no commit, and keeps the operator's staged file.
git init -q -b main "$S/empty" || exit 1
printf 'notes\n' > "$S/empty/NOTES"; git -C "$S/empty" add NOTES
t_status "full setup on a rig with no commits" 0 create --city "$S/ec" --rig-name demo --rig-path "$S/empty"
t_eq "no commits: HEAD still unborn" "" "$(git -C "$S/empty" rev-parse -q --verify HEAD)"
t_eq "no commits: only the operator's file is staged" NOTES "$(git -C "$S/empty" diff --cached --name-only)"
t_eq "no commits: .gitignore untracked, store ignored" \
  "$(printf 'A  NOTES\n?? .gitignore')" "$(git -C "$S/empty" status --porcelain=v1 --untracked-files=all)"
t_contains "no commits: gc's entries in .gitignore" "/.agents/" "$(cat "$S/empty/.gitignore")"
t_contains "no commits: rig store pinned" "dolt.auto-commit: on" "$(cat "$S/empty/.beads/config.yaml")"

# The same with a .gitignore the operator had already written but not committed.
git init -q -b main "$S/empty2" || exit 1
printf 'build/\n' > "$S/empty2/.gitignore"
t_status "full setup on a rig with no commits and its own .gitignore" 0 create --city "$S/ec2" --rig-name demo --rig-path "$S/empty2"
t_eq "own .gitignore: nothing staged" "" "$(git -C "$S/empty2" diff --cached --name-only)"
t_contains "own .gitignore: operator's rule kept" "build/" "$(cat "$S/empty2/.gitignore")"

# A store gc commits anyway (here: staged with -f) is reported, not hidden.
new_rig "$S/forced"
t_status "a commit made by gc rig add fails setup" 1 env BF_STUB_FORCE=1 \
  "$BASH" "$CREATE" --city "$S/xc" --rig-name demo --rig-path "$S/forced"
t_contains "says a commit was made" "gc rig add committed to the rig's current branch" "$T_OUT"

# rig add refuses a rig that tracks .beads/ in an existing city.
before="$(state "$S/tracked")"
t_status "rig add refuses it" 2 "$T_ROOT/bin/bulletfarm" --city "$S/fc" rig add "$S/tracked" --yes --repo example/other
t_contains "rig add names the conflict" "the rig tracks .beads/ in git" "$T_OUT"
t_eq "rig add left the rig unchanged" "$before" "$(state "$S/tracked")"
t_not_contains "rig add never reached gc" "rig add $S/tracked" "$(cat "$BF_STUB_LOG")"

# --- preflight reports a bound rig that tracks .beads/ -------------------------
git -C "$S/full" add -f .beads/config.yaml
t_status "preflight fails" 1 preflight
t_contains "rig-beads names the problem" "FAIL  rig-beads        the rig tracks 1 files under .beads/" "$T_OUT"
t_contains "rig-beads says how to fix it" "rm -r --cached .beads" "$T_OUT"
git -C "$S/full" rm -q --cached .beads/config.yaml

# --- the real gc and bd (slow; starts and stops store servers) ------------------
if [ "${BF_TEST_PIPELINE_LIVE:-0}" = 1 ] && [ -x "$(PATH="${PATH#"$S/bin:"}" command -v gc)" ]; then
  PATH="${PATH#"$S/bin:"}"
  export GC_HOME="$S/gc-home"; mkdir -p "$GC_HOME"
  live="$S/live-city"
  trap 'gc stop "$live" >/dev/null 2>&1 || true; t_cleanup' EXIT
  new_rig "$S/live"
  head="$(git -C "$S/live" rev-parse HEAD)"
  t_status "real gc: setup succeeds" 0 create --city "$live" --rig-name demo --rig-path "$S/live"
  t_eq "real gc: no commit in the rig" "$head" "$(git -C "$S/live" rev-parse HEAD)"
  t_eq "real gc: nothing under .beads/ tracked" "" "$(git -C "$S/live" ls-files -- .beads)"
  t_eq "real gc: only .gitignore modified" " M .gitignore" "$(git -C "$S/live" status --porcelain=v1 --untracked-files=all)"
  t_contains "real gc: rig store pinned" "dolt.auto-commit: on" "$(cat "$S/live/.beads/config.yaml")"
  t_status "real gc: tracked .beads/ refused" 2 create --city "$S/live-2" --rig-name demo --rig-path "$S/tracked"
else
  printf '  (BF_TEST_PIPELINE_LIVE=1 adds the real gc and bd)\n'
fi

t_done
