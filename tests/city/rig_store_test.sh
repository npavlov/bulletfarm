# Contract: setup never changes what a rig's git repository tracks (bf-upa).
# gc keeps the rig's bead store in <rig>/.beads and rewrites its files, and the
# bd init behind `gc rig add` commits .beads/ unless git ignores it. So:
#   - the .beads/ a project tracks is kept out of a clean checkout, so gc's store
#     has the place and git still has the project's files; create.sh (also
#     --render-only), init and rig add refuse a checkout whose .beads/ is in use,
#     and the pack's own repository, before writing anything;
#   - otherwise setup ignores <rig>/.beads/ in .git/info/exclude, bd init's
#     commit cannot happen, and only the rig's .gitignore is left modified;
#   - preflight fails a bound rig whose tracked .beads/ is on disk, or whose target
#     branch would bring one;
#   - the rig store is never the Beads database a project shares through its git
#     origin, and a rig is never named like its city.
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
    # What bd init would read from the git origin (bd 1.3.4 clones refs/dolt/data).
    seen="$(git -C "$rig" remote get-url origin 2>/dev/null)"
    printf 'origin=%s data=%s local-only=%s\n' "$seen" \
      "$([ -n "$seen" ] && git ls-remote "$seen" refs/dolt/data | wc -l | tr -d ' ')" "${BD_DOLT_LOCAL_ONLY:-}" > "$BF_STUB_LOG.origin"
    printf 'issue_prefix: demo\ngc.endpoint_origin: inherited_city\n' > "$rig/.beads/config.yaml"
    [ -z "$seen" ] || printf 'sync:\n    remote: "%s"\n' "$seen" >> "$rig/.beads/config.yaml"
    printf '{}\n' > "$rig/.beads/metadata.json"
    : > "$rig/.beads.gate.lock"
    printf '\n# Beads / Dolt files (added by bd init)\n.dolt/\n.beads.gate.lock\n' >> "$rig/.gitignore"
    add=(add); [ "${BF_STUB_FORCE:-0}" = 1 ] && add=(add -f)
    if git -C "$rig" "${add[@]}" .beads/ .gitignore 2>/dev/null; then
      git -C "$rig" -c user.name=bd -c user.email=bd@example.invalid -c core.hooksPath= \
        commit -q --no-verify -m 'bd init: initialize beads issue tracking'
    fi
    printf '\n# Gas City\n.beads/*\n!.beads/identity.toml\n/.gc/\n/.claude/\n/.agents/\n' >> "$rig/.gitignore"
    printf '\n[[rig]]\nname = "%s"\npath = "%s"\n' "$5" "$rig" >> "$city/.gc/site.toml" ;;
  'rig list')
    [ -z "${BF_STUB_BRANCH:-}" ] || printf '{"rigs":[{"name":"demo","default_branch":"%s"}]}\n' "$BF_STUB_BRANCH" ;;
esac
# Like bd init behind gc 1.5.3, a new store has the origin it saw as a remote.
case "$*" in
  *dolt_remotes*)
    seen="$(sed -n 's/^origin=\([^ ][^ ]*\) .*/\1/p' "$BF_STUB_LOG.origin" 2>/dev/null)"
    if [ -n "${BF_STUB_REMOTES:-}" ]; then echo "$BF_STUB_REMOTES"
    elif [ -n "$seen" ] && [ ! -e "$BF_STUB_LOG.removed" ]; then printf '[{"name":"origin","url":"%s"}]\n' "$seen"
    else echo '[]'; fi ;;
  *"dolt_remote('remove','origin')"*) : > "$BF_STUB_LOG.removed" ;;
esac
exit 0
STUB
printf '#!/bin/sh\n[ "$1" = -C ] && { echo demo; exit 0; }\necho "bd version 1.3.4"\n' > "$S/bin/bd"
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

# --- a tracked .beads/ in use is refused, in every mode, before any write -------
new_rig "$S/tracked"
mkdir -p "$S/tracked/.beads"
printf '# the project uses Beads itself\nissue-prefix: wid\n' > "$S/tracked/.beads/config.yaml"
printf '{"database":"wid"}\n' > "$S/tracked/.beads/metadata.json"
printf 'dolt/\n' > "$S/tracked/.beads/.gitignore"
git -C "$S/tracked" add .beads && git "${GIT_ID[@]}" -C "$S/tracked" commit -qm beads || exit 1
git clone -q --bare "$S/tracked" "$S/tracked.git"
mkdir "$S/tracked/.beads/dolt"; printf 'issues\n' > "$S/tracked/.beads/dolt/data"
before="$(state "$S/tracked")"
exclude="$S/tracked/.git/info/exclude"
exclude_before="$(cat "$exclude" 2>/dev/null)"

t_status "render-only refuses a rig that tracks .beads/" 2 create --render-only --city "$S/c1" --rig-name demo --rig-path "$S/tracked"
t_contains "names the conflict" "the rig tracks .beads/ in git: $S/tracked (3 files" "$T_OUT"
t_contains "says why" "has a Beads store or changes of its own there" "$T_OUT"
t_contains "says how to proceed" "bind a separate clone" "$T_OUT"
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

for problem in changes hooks sparse; do
  git clone -q "$S/tracked.git" "$S/no-$problem"
  case "$problem" in
    changes) printf 'more: 1\n' >> "$S/no-changes/.beads/config.yaml"; why="changes of its own there" ;;
    hooks) git -C "$S/no-hooks" config core.hooksPath .beads/hooks; why="git hooks run from there" ;;
    sparse) git -C "$S/no-sparse" sparse-checkout set --no-cone '/*' '!/docs/'; why="sparse checkout settings of its own" ;;
  esac
  before="$(state "$S/no-$problem")"
  t_status "refused: $problem" 2 create --render-only --city "$S/c5" --rig-name demo --rig-path "$S/no-$problem"
  t_contains "says which problem: $problem" "$why" "$T_OUT"
  t_eq "left as it was: $problem" "$before" "$(state "$S/no-$problem")"
done

# --- a clean clone keeps the project's .beads/ in git and off the disk ----------
git clone -q "$S/tracked.git" "$S/clone"
printf 'issue-prefix: wid\nsync:\n    remote: "git+https://example.org/wid.git"\n' > "$S/tracked/.beads/config.yaml"
git "${GIT_ID[@]}" -C "$S/tracked" commit -qam 'share the backlog' && git -C "$S/tracked" push -q "$S/tracked.git" main
git -C "$S/clone" pull -q
head="$(git -C "$S/clone" rev-parse HEAD)"
t_status "a stopped setup of a clone that tracks .beads/" 1 env BF_STUB_RIG_FAILS=1 "$BASH" "$CREATE" --city "$S/tc" --rig-name demo --rig-path "$S/clone"
t_status "the same command finishes it" 0 create --city "$S/tc" --rig-name demo --rig-path "$S/clone"
t_eq "HEAD unchanged" "$head" "$(git -C "$S/clone" rev-parse HEAD)"
t_eq "git sees no change, not even in .gitignore" "" "$(git -C "$S/clone" status --porcelain=v1 --untracked-files=all)"
t_contains "gc's store has the place" "gc.endpoint_origin: inherited_city" "$(cat "$S/clone/.beads/config.yaml")"
t_contains "it is pinned" "dolt.auto-commit: on" "$(cat "$S/clone/.beads/config.yaml")"
t_not_contains "it is not the project's shared database" "example.org" "$(cat "$S/clone/.beads/config.yaml")"
for entry in /.beads/ /.gc/ /.claude/ /.agents/; do
  t_eq "ignored in this clone: $entry" 1 "$(grep -Fxc "$entry" "$S/clone/.git/info/exclude")"
done
store="$(cat "$S/clone/.beads/config.yaml")"
printf 'note: 1\n' >> "$S/tracked/.beads/config.yaml"
git "${GIT_ID[@]}" -C "$S/tracked" commit -qam 'change a Beads setting' && git -C "$S/tracked" push -q "$S/tracked.git" main
t_status "a pull that changes the project's .beads/" 0 git -C "$S/clone" pull -q
t_eq "leaves the store alone" "$store" "$(cat "$S/clone/.beads/config.yaml")"
rig_beads() { env PATH="$S/bin:/usr/bin:/bin" BF_STUB_BRANCH="${2:-}" "$BASH" "$T_ROOT/commands/preflight/run.sh" --city "$1" --rig demo --json 2>&1 | grep -o '{"name":"rig-beads"[^}]*}'; }
t_contains "preflight accepts it" '"ok":true' "$(rig_beads "$S/tc" main)"
t_contains "and says how it is set up" "kept out of the checkout, apart from the rig's bead store" "$(rig_beads "$S/tc" main)"
git -C "$S/tracked" rm -rqf --cached .beads && git "${GIT_ID[@]}" -C "$S/tracked" commit -qm 'stop tracking' && git -C "$S/tracked" push -q "$S/tracked.git" main:untracked
git -C "$S/clone" fetch -q origin untracked:refs/remotes/origin/untracked
t_contains "preflight warns before a pull that would delete the store's files" "copy them before it" "$(rig_beads "$S/tc" untracked)"
git -C "$S/tracked" reset -q HEAD~1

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

# --- a project that shares its own Beads database through origin (bf-1rk.3.33) --
new_rig "$S/shared"
git clone -q --bare "$S/shared" "$S/shared.git"
git -C "$S/shared.git" update-ref refs/dolt/data HEAD
git -C "$S/shared" remote add origin "$S/shared.git"
git_config="$(cat "$S/shared/.git/config")"
t_status "setup with a shared Beads database on origin" 0 create --city "$S/sc" --rig-name demo --rig-path "$S/shared"
seen="$(cat "$BF_STUB_LOG.origin")"
t_contains "bd init sees an origin without Beads data" " data=0 local-only=true" "$seen"
t_not_contains "bd init does not see the real origin" "$S/shared.git" "$seen"
t_eq "the stand-in repository is gone" no "$(o="${seen#origin=}"; [ -e "${o%% *}" ] && echo yes || echo no)"
t_eq "the stand-in is not left as the store's remote" yes "$([ -e "$BF_STUB_LOG.removed" ] && echo yes || echo no)"
t_eq "the store names no shared database" "" "$(grep -E 'sync|remote' "$S/shared/.beads/config.yaml")"
t_eq "the rig's git config is unchanged" "$git_config" "$(cat "$S/shared/.git/config")"
new_rig "$S/remote"
t_status "a store that still has a remote fails setup" 1 env BF_STUB_REMOTES='[{"name":"origin","url":"u"}]' \
  "$BASH" "$CREATE" --city "$S/rmc" --rig-name demo --rig-path "$S/remote"
t_contains "says so" "has a Dolt remote" "$T_OUT"

( . "$T_ROOT/lib/rig-setup.sh"; . "$T_ROOT/lib/common.sh"; bf_store_pin "$S/shared"
  export BF_STUB_REMOTES='[{"name":"origin","url":"u"}]'; bf_register_rig "$S/sc" again "$S/shared" main ) > "$S/again.log" 2>&1
again=$?
[ "$again" -eq 0 ] || cat "$S/again.log"
t_eq "a store kept from an earlier setup is bound again: its remote is preflight's finding" 0 "$again"

new_rig "$S/own"
mkdir -p "$S/own/.beads"; printf '/.beads/\n' >> "$S/own/.git/info/exclude"
printf 'issue-prefix: own\nsync:\n    remote: "git+https://example.org/own.git"\n' > "$S/own/.beads/config.yaml"
before="$(cat "$S/own/.beads/config.yaml")"
t_status "a checkout with the project's shared database is refused" 2 create --city "$S/oc" --rig-name demo --rig-path "$S/own"
t_contains "says to use a separate clone" "bind a separate clone" "$T_OUT"
t_eq "no city created for it" no "$([ -e "$S/oc" ] && echo yes || echo no)"
t_eq "its store config is unchanged" "$before" "$(cat "$S/own/.beads/config.yaml")"
printf 'issue-prefix: own\ndolt.auto-commit: on\nsync.remote: git+https://example.org/own.git\n' > "$S/own/.beads/config.yaml"
t_status "a store Bullet Farm set up before is accepted" 0 create --render-only --city "$S/oc2" --rig-name demo --rig-path "$S/own"
printf 'issue-prefix: own\nsync:\n    remote: /tmp/bf-no-origin.abc123\n' > "$S/own/.beads/config.yaml"
t_status "so is one a stopped setup left" 0 create --render-only --city "$S/oc3" --rig-name demo --rig-path "$S/own"

# --- a rig named like its city never gets an agent (bf-1rk.3.34) ----------------
: > "$BF_STUB_LOG"
new_rig "$S/widget"
t_status "create.sh refuses the city's own name" 2 create --city "$S/cities/widget" --rig-name widget --rig-path "$S/widget"
t_contains "says why" "gc starts no agent for a rig named like its city" "$T_OUT"
t_contains "says what to pass" "--rig-name or --city-name" "$T_OUT"
t_status "init refuses it" 2 "$T_ROOT/bin/bulletfarm" init --yes --allow-temporary --city "$S/cities/widget" --rig-path "$S/widget" --repo example/widget
t_contains "init says what to pass" "pass another --rig-name or --city-name" "$T_OUT"
t_eq "nothing was created" no "$([ -e "$S/cities" ] && echo yes || echo no)"
t_eq "gc never ran for it" "" "$(cat "$BF_STUB_LOG")"
t_status "another city name is fine" 0 create --city "$S/cities/widget" --city-name works --rig-name widget --rig-path "$S/widget"
new_rig "$S/works"
t_status "rig add refuses the city's own name" 2 "$T_ROOT/bin/bulletfarm" --city "$S/cities/widget" rig add "$S/works" --yes --repo example/works
t_contains "rig add says what to pass" "pass another name with --name" "$T_OUT"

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

# rig add refuses a tracked .beads/ in use in an existing city.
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

# A rig bound on a branch of its own while the target branch tracks .beads/: the
# switch would write the project's files over the store, unless prepared.
git -C "$S/full" fetch -q "$S/tracked.git" main:refs/remotes/origin/main
t_contains "preflight fails before the switch" '"ok":false' "$(rig_beads "$S/fc" main)"
t_contains "and names the danger" "would overwrite the rig's bead store" "$(rig_beads "$S/fc" main)"
fix="$(rig_beads "$S/fc" main | jq -r .fix)"
t_status "its fix runs" 0 "$BASH" -c "$fix"
t_contains "then it passes" '"ok":true' "$(rig_beads "$S/fc" main)"
store="$(cat "$S/full/.beads/config.yaml")"
t_status "the switch" 0 git -C "$S/full" checkout -q --detach origin/main
t_eq "keeps the store" "$store" "$(cat "$S/full/.beads/config.yaml")"
git -C "$S/full" checkout -q -- .gitignore; git -C "$S/full" remote add origin "$S/tracked.git"
printf '{}\n' > "$S/full/.beads/metadata.json"
( . "$T_ROOT/lib/rig-setup.sh"; bf_register_rig "$S/fc" moved "$S/full" main ) > "$S/moved.log" 2>&1
t_eq "binding it again" 0 $?
t_eq "moves gc's ignore entries out of the project's .gitignore" "A  NOTES" "$(git -C "$S/full" status --porcelain=v1 --untracked-files=all)"

# --- the real gc and bd (slow; starts and stops store servers) ------------------
if [ "${BF_TEST_PIPELINE_LIVE:-0}" = 1 ] && [ -x "$(PATH="${PATH#"$S/bin:"}" command -v gc)" ]; then
  PATH="${PATH#"$S/bin:"}"
  export GC_HOME="$S/gc-home"; mkdir -p "$GC_HOME"
  live="$S/live-city"
  trap 't_stop_city "$live" "$S/live" "$S/lshared" "$S/lclone"; t_cleanup' EXIT
  new_rig "$S/live"
  head="$(git -C "$S/live" rev-parse HEAD)"
  t_status "real gc: setup succeeds" 0 create --city "$live" --rig-name demo --rig-path "$S/live"
  t_eq "real gc: no commit in the rig" "$head" "$(git -C "$S/live" rev-parse HEAD)"
  t_eq "real gc: nothing under .beads/ tracked" "" "$(git -C "$S/live" ls-files -- .beads)"
  t_eq "real gc: only .gitignore modified" " M .gitignore" "$(git -C "$S/live" status --porcelain=v1 --untracked-files=all)"
  t_contains "real gc: rig store pinned" "dolt.auto-commit: on" "$(cat "$S/live/.beads/config.yaml")"
  # A project whose Beads database lives on its git origin.
  new_rig "$S/lshared"
  git clone -q --bare "$S/lshared" "$S/lshared.git"
  git clone -q "$S/lshared.git" "$S/owner" 2>/dev/null
  (cd "$S/owner" && bd init --prefix own --non-interactive --skip-agents --skip-hooks &&
    bd create --title 'The project backlog' --type task && bd dolt push --yes) >"$S/owner.log" 2>&1
  t_eq "real bd: origin holds the project's database" 1 "$(git ls-remote "$S/lshared.git" refs/dolt/data | wc -l | tr -d ' ')"
  data="$(git ls-remote "$S/lshared.git" refs/dolt/data)"
  git -C "$S/lshared" remote add origin "$S/lshared.git"
  t_status "real gc: a rig with a shared database" 0 env PATH="$PATH" "$BASH" -c \
    '. "$1/lib/common.sh"; . "$1/lib/rig-setup.sh"; bf_register_rig "$2" second "$3" main sec' _ "$T_ROOT" "$live" "$S/lshared"
  t_eq "real gc: its store has no issue of the project" 0 "$(gc --city "$live" bd --rig second list --all --json 2>/dev/null | jq '[.[] | select(.title == "The project backlog")] | length')"
  t_eq "real gc: its store has no Dolt remote" '[]' "$(gc --city "$live" bd --rig second sql --json 'select name from dolt_remotes' 2>/dev/null | tr -d ' \n')"
  t_eq "real gc: origin's database is unchanged" "$data" "$(git ls-remote "$S/lshared.git" refs/dolt/data)"
  # A clone of a project that tracks its Beads files, issues included.
  printf '{"id":"wid-1","title":"The tracked backlog","status":"open","priority":2,"issue_type":"task","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}\n' > "$S/tracked/.beads/issues.jsonl"
  git -C "$S/tracked" add .beads/issues.jsonl && git "${GIT_ID[@]}" -C "$S/tracked" commit -qm issues && git -C "$S/tracked" push -q "$S/tracked.git" main
  git clone -q "$S/tracked.git" "$S/lclone"; tree="$(git -C "$S/lclone" ls-tree -r HEAD)"
  t_status "real gc: a clone that tracks .beads/" 0 env PATH="$PATH" "$BASH" -c \
    '. "$1/lib/common.sh"; . "$1/lib/rig-setup.sh"; bf_register_rig "$2" third "$3" main thr' _ "$T_ROOT" "$live" "$S/lclone"
  t_eq "real gc: git sees no change in it" "" "$(git -C "$S/lclone" status --porcelain=v1 --untracked-files=all)"
  t_eq "real gc: its commits are unchanged" "$tree" "$(git -C "$S/lclone" ls-tree -r HEAD)"
  t_eq "real gc: the store starts empty" 0 "$(gc --city "$live" bd --rig third list --all --json 2>/dev/null | jq '[.[] | select(.title == "The tracked backlog")] | length')"
  t_status "real gc: the store takes an issue" 0 gc --city "$live" bd --rig third create --title 'A run' --type task
  t_eq "real gc: git still sees no change" "" "$(git -C "$S/lclone" status --porcelain=v1 --untracked-files=all)"
  t_status "real gc: tracked .beads/ in use refused" 2 create --city "$S/live-2" --rig-name demo --rig-path "$S/tracked"
else
  printf '  (BF_TEST_PIPELINE_LIVE=1 adds the real gc and bd)\n'
fi

t_done
