# Exercise the operator entry point with gc and bd replaced by local stubs.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
mkdir -p "$S/bin"
git init -q "$S/rig"
printf 'existing/\n.gc/' > "$S/rig/.gitignore"
cat > "$S/bin/gc" <<'STUB'
#!/bin/sh
case "$1 $2" in
  'version ') echo '1.5.1' ;;
  'init --file')
    for city do :; done
    mkdir -p "$city/.beads"
    touch "$city/.beads/config.yaml" ;;
  'rig add')
    printf '%s\n' "$@" > .gc/rig-add.args
    mkdir -p "$3/.beads"
    touch "$3/.beads/config.yaml"
    printf '\n[[rig]]\nname = "%s"\npath = "%s"\n' "$5" "$3" >> .gc/site.toml ;;
esac
STUB
printf '#!/bin/sh\necho "bd version 1.3.4"\n' > "$S/bin/bd"
for cli_name in claude gh glab; do
  printf '#!/bin/sh\nexit "${BF_TEST_AUTH:-0}"\n' > "$S/bin/$cli_name"
done
chmod +x "$S/bin/"*
unset BULLETFARM_INIT_YES BULLETFARM_HARNESS BULLETFARM_RUN_MODE BULLETFARM_DEFAULT_BRANCH BULLETFARM_FORGE_REPO GC_CITY GC_CITY_PATH
unset BULLETFARM_RIG BULLETFARM_RIG_DIR BULLETFARM_CITY_DIR BULLETFARM_WORKTREE_BASE BULLETFARM_FORGE
wizard() {
  printf '\n\nwidget\nrelease\n%s\ngitlab\nteam/group/widget\nclaude\nautomatic\n%s\n' "$2" "$3" |
    PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" --city "$S/$1" --rig "$S/rig" init
}
t_status "decline" 1 wizard city "$S/custom base" no
t_contains "summary before approval" "Run mode:       automatic" "$T_OUT"
t_eq "decline makes no directory" no "$([ -e "$S/city" ] && echo yes || echo no)"
t_status "worktree base within rig" 2 wizard city "$S/rig/base" yes
t_eq "invalid input makes no directory" no "$([ -e "$S/city" ] && echo yes || echo no)"
t_status "EOF cancels" 1 "$T_ROOT/bin/bulletfarm" init </dev/null
t_status "confirmed init" 0 wizard city "$S/custom base" yes
t_contains "wizard checks the new city" "preflight: ready" "$T_OUT"
t_contains "gc receives chosen branch" "$(printf '%s\n' --default-branch release)" "$(cat "$S/city/.gc/rig-add.args")"
for d in "$S/city" "$S/rig"; do
  t_contains "store pinned at $d" "dolt.auto-commit: on" "$(cat "$d/.beads/config.yaml")"
done
t_eq "existing ignores preserved, missing entries appended" "$(printf 'existing/\n.gc/\n/.claude/\n/.agents/')" "$(cat "$S/rig/.gitignore")"
cfg="$S/city/.gc/bulletfarm.conf"
t_eq "branch" release "$(git config --file "$cfg" rig.widget.defaultBranch)"
t_eq "repository" team/group/widget "$(git config --file "$cfg" rig.widget.repository)"
t_eq "run mode" automatic "$(git config --file "$cfg" rig.widget.runMode)"
. "$T_ROOT/lib/rig-dir.sh"
bf_resolve_rig "$S/city"
t_eq "resolver uses configured base" "$S/custom base" "$BF_WORKTREE_BASE"
t_eq "resolver uses configured forge" gitlab "$BF_RIG_FORGE"
t_status "existing city is preserved" 2 wizard city "$S/other" yes
cli() { PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" init "$@" </dev/null; }
t_status "non-interactive minimal flags" 0 cli --yes --city "$S/minimal" --rig-path="$S/rig" --repo example/widget
t_contains "safe run mode by default" "Run mode:       manual" "$T_OUT"
t_status "missing repository" 2 cli --yes --city "$S/missing" --rig-path "$S/rig"
t_eq "missing answer writes nothing" no "$([ -e "$S/missing" ] && echo yes || echo no)"
t_status "bad mode" 2 cli --yes --city "$S/bad" --rig-path "$S/rig" --repo example/widget --mode invalid
t_status "missing option value" 2 cli --harness --yes
t_status "unknown option" 2 cli --force
t_status "all answers supplied by environment, flags take precedence" 0 env \
  PATH="$S/bin:$PATH" BULLETFARM_INIT_YES=1 BULLETFARM_CITY_DIR="$S/env-city" \
  BULLETFARM_RIG_DIR="$S/rig" BULLETFARM_RIG=envrig BULLETFARM_DEFAULT_BRANCH=stable \
  BULLETFARM_WORKTREE_BASE="$S/env base" BULLETFARM_FORGE=gitlab BULLETFARM_FORGE_REPO=group/widget \
  BULLETFARM_HARNESS=claude BULLETFARM_RUN_MODE=automatic \
  "$T_ROOT/bin/bulletfarm" init --default-branch=release </dev/null
cfg="$S/env-city/.gc/bulletfarm.conf"
t_eq "flag beats branch environment" release "$(git config --file "$cfg" rig.envrig.defaultBranch)"
t_eq "worktree base from environment" "$S/env base" "$(git config --file "$cfg" rig.envrig.worktreeBase)"
t_eq "mode from environment" automatic "$(git config --file "$cfg" rig.envrig.runMode)"
t_eq "repo from environment" group/widget "$(git config --file "$cfg" rig.envrig.repository)"
t_status "setup reports preflight failures" 1 env PATH="$S/bin:$PATH" BF_TEST_AUTH=1 \
  "$T_ROOT/bin/bulletfarm" init --yes --city "$S/unready" --rig-path "$S/rig" --repo example/widget
t_contains "failed check identifies remediation" "claude auth login" "$T_OUT"
t_contains "setup reports created city" "city created, but preflight failed" "$T_OUT"
t_eq "preflight failure preserves setup" yes "$([ -f "$S/unready/city.toml" ] && echo yes)"
t_eq "ignores are idempotent" 1 "$(grep -Fxc '/.claude/' "$S/rig/.gitignore")"
t_done
