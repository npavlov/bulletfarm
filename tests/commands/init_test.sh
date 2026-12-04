# Exercise the operator entry point with gc and bd replaced by local stubs.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
mkdir -p "$S/bin"
git init -q "$S/rig"
cat > "$S/bin/gc" <<'STUB'
#!/bin/sh
case "$1 $2" in
  'init --file')
    for city do :; done
    mkdir -p "$city/.beads"
    touch "$city/.beads/config.yaml" ;;
  'rig add')
    mkdir -p "$3/.beads"
    touch "$3/.beads/config.yaml"
    printf '\n[[rig]]\nname = "%s"\npath = "%s"\n' "$5" "$3" >> .gc/site.toml ;;
esac
STUB
printf '#!/bin/sh\nexit 0\n' > "$S/bin/bd"
chmod +x "$S/bin/"*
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
cfg="$S/city/.gc/bulletfarm.conf"
t_eq "branch" release "$(git config --file "$cfg" rig.widget.defaultBranch)"
t_eq "repository" team/group/widget "$(git config --file "$cfg" rig.widget.repository)"
t_eq "run mode" automatic "$(git config --file "$cfg" rig.widget.runMode)"
. "$T_ROOT/lib/rig-dir.sh"
bf_resolve_rig "$S/city"
t_eq "resolver uses configured base" "$S/custom base" "$BF_WORKTREE_BASE"
t_eq "resolver uses configured forge" gitlab "$BF_RIG_FORGE"
t_status "existing city is preserved" 2 wizard city "$S/other" yes
t_done
