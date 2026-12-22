# Pin dispatch provenance in actual gc/bd stores without starting agents.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped gc dispatch fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"
t_claude_trusts "$s/claude-config" "$rig"
export GC_HOME="$s/gc-home" BULLETFARM_WORKTREE_BASE="$s/worktrees"
mkdir -p "$GC_HOME" "$s/bin"
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture
git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/.bulletfarm"
printf 'Read the report.\n' > "$rig/specs/report/source.md"
printf 'A\n' > "$rig/target.txt"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema=1
languages=[]
[surfaces]
source=["**"]
[commands]
test="test -f target.txt"
PROFILE
git -C "$rig" add . && git -C "$rig" commit -qm A &&
  git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
a="$(git -C "$rig" rev-parse HEAD)"
cat > "$s/bin/claude" <<'STUB'
#!/bin/bash
[ "$*" = 'auth status' ]
STUB
cat > "$s/bin/gh" <<'STUB'
#!/bin/bash
case " $* " in *" auth status "*) exit 0 ;; *) exit 1 ;; esac
STUB
chmod +x "$s/bin/claude" "$s/bin/gh"
export PATH="$s/bin:$PATH"
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
"$T_ROOT/city/create.sh" --city "$city" --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 't_stop_city "$city" "$rig"; t_cleanup' EXIT
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"
rig_before="$(git -C "$rig" status --porcelain --untracked-files=all)"
engine() { gc --city "$city" --rig fixture "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig fixture "$@"; }
field() { engine bd show "$1" --json | jq -r ".[0]$2"; }

# The origin is a local path: the forge comes only from the rig's settings,
# and dispatch refuses a run that could never open its draft.
conf="$city/.gc/bulletfarm.conf"
git config --file "$conf" rig.fixture.forge github
git config --file "$conf" rig.fixture.host fixture.invalid
t_status 'dispatch refused without a forge repository' 1 bf dispatch specs/report --flow direct --mode automatic --json
t_contains 'names the repository setting' 'rig.fixture.repository' "$T_OUT"
t_eq 'refused dispatch creates no run' 0 "$(engine bd list --type convoy --json | jq 'length')"
git config --file "$conf" rig.fixture.repository example-org/widgets

# Fail only the checkout operation, after dispatch has committed its initial
# run record. No hook in production code and no write to the rig are needed.
real_git="$(command -v git)"
cat > "$s/bin/git" <<STUB
#!/bin/bash
case " \$* " in *" worktree add "*) exit 1 ;; *) exec "$real_git" "\$@" ;; esac
STUB
chmod +x "$s/bin/git"
for flow in full direct; do
  for kind in folder link; do
    spec=specs/report
    [ "$kind" = folder ] || spec=https://example.invalid/specs/report
    t_status "$flow $kind startup interrupted after run creation" 1 bf dispatch "$spec" --flow "$flow" --mode automatic --json
    run="$(printf '%s\n' "$T_OUT" | sed -n 's/.*Resume with bulletfarm resume \([a-z0-9][a-z0-9-]*\).*/\1/p')"
    t_eq "$flow $kind failure returned a run" yes "$([ -n "$run" ] && echo yes || echo no)"
    [ -n "$run" ] || continue
    t_eq "$flow $kind start persisted before checkout" "$a" "$(field "$run" '.metadata["bf.start_commit"]')"
    t_eq "$flow $kind target persisted before checkout" main "$(field "$run" '.metadata["bf.target"]')"
    t_eq "$flow $kind forge recorded from the rig's settings" github/example-org/widgets/fixture.invalid \
      "$(field "$run" '.metadata | "\(.["bf.forge"])/\(.["bf.forge_repo"])/\(.["bf.forge_host"])"')"
    t_status "$flow $kind interrupted checkout absent" 1 test -e "$BULLETFARM_WORKTREE_BASE/$run/run"
    printf '%s\n' "$run" >> "$s/runs-$flow-$kind"
  done
done
rm -f "$s/bin/git"

# Advance origin only after every initial run record exists.
git clone -q "$remote" "$s/peer" || exit 1
git -C "$s/peer" config user.name Fixture
git -C "$s/peer" config user.email fixture@example.invalid
printf 'B\n' > "$s/peer/target.txt"
git -C "$s/peer" commit -qam B && git -C "$s/peer" push -q origin main || exit 1
b="$(git -C "$s/peer" rev-parse HEAD)"
t_status 'remote target advanced' 1 test "$a" = "$b"

for flow in full direct; do
  for kind in folder link; do
    run="$(cat "$s/runs-$flow-$kind")"
    t_status "$flow $kind resume uses recorded start" 0 bf dispatch --resume "$run" --json
    tree="$BULLETFARM_WORKTREE_BASE/$run/run"
    head="$(git -C "$tree" rev-parse HEAD)"
    if [ "$kind" = folder ]; then
      t_eq "$flow folder initial checkout is A" "$a" "$head"
    else
      t_eq "$flow linked spec commit starts at A" "$a" "$(git -C "$tree" rev-parse HEAD^)"
      t_status "$flow linked implementation base is distinct" 1 test "$a" = "$head"
    fi
    t_eq "$flow $kind provenance remains A after resume" "$a" "$(field "$run" '.metadata["bf.start_commit"]')"
    t_eq "$flow $kind implementation base matches prepared checkout" "$head" "$(field "$run" '.metadata["bf.implementation_base"]')"
    t_status "$flow $kind repeated resume preserves checkout" 0 bf dispatch --resume "$run" --json
    t_eq "$flow $kind repeated resume does not move head" "$head" "$(git -C "$tree" rev-parse HEAD)"
  done
done

run="$(cat "$s/runs-full-folder")"; tree="$BULLETFARM_WORKTREE_BASE/$run/run"
git -C "$rig" fetch -q origin main || exit 1
t_status 'intentional update integrates B' 0 /bin/bash -c '. "$1/worktree.sh"; bf_worktree_update "$2" "$3" "$4" "$5" "$6"' update "$T_ROOT/lib" "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" "$(git -C "$tree" rev-parse HEAD)" "$b"
t_status 'updated branch contains B' 0 git -C "$tree" merge-base --is-ancestor "$b" HEAD
t_status 'updated branch retains A' 0 git -C "$tree" merge-base --is-ancestor "$a" HEAD
t_eq 'intentional update preserves original start' "$a" "$(field "$run" '.metadata["bf.start_commit"]')"

legacy="$(engine bd create 'Legacy feature' --type convoy --metadata '{"bf.rig":"fixture","bf.flow":"direct","bf.mode":"automatic","bf.phase":"preparing","bf.plan_generation":"0","bf.spec_ref":"specs/report","bf.target":"main","bf.tester":"true"}' --silent)" || exit 1
t_status 'legacy resume refuses to guess provenance' 1 bf dispatch --resume "$legacy" --json
t_contains 'legacy diagnostic is truthful' 'no pinned starting commit' "$T_OUT"
t_status 'legacy refusal creates no checkout' 1 test -e "$BULLETFARM_WORKTREE_BASE/$legacy/run"
t_eq 'rig checkout was not modified by dispatch' "$rig_before" "$(git -C "$rig" status --porcelain --untracked-files=all)"
t_done
