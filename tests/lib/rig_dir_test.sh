# Contract: lib/rig-dir.sh — rig name and directory from the env override,
# then gc's env, then .gc/site.toml; otherwise a loud failure. The rig is never
# derived from the city's location.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/rig-dir.sh"

t_scratch
S="$T_SCRATCH"
mkdir -p "$S/city/.gc" "$S/rig-a" "$S/rig-b" "$S/rig-env"
: > "$S/city/city.toml"
unset BULLETFARM_RIG BULLETFARM_RIG_DIR BULLETFARM_WORKTREE_BASE GC_RIG GC_RIG_ROOT

site() { printf '%s\n' "$@" > "$S/city/.gc/site.toml"; }

# One bound rig: name and path come from site.toml.
site 'workspace_name = "c"' '' '[[rig]]' 'name = "alpha"' "path = \"$S/rig-a\""
bf_resolve_rig "$S/city"
t_eq "single rig name" "alpha" "$BF_RIG_NAME"
t_eq "single rig dir" "$S/rig-a" "$BF_RIG_DIR"
t_eq "default worktree base" "$S/city/worktrees/alpha" "$BF_WORKTREE_BASE"

BULLETFARM_WORKTREE_BASE="$S/wt" bf_resolve_rig "$S/city"
t_eq "worktree base override" "$S/wt" "$BF_WORKTREE_BASE"

BULLETFARM_RIG_DIR="$S/rig-env" bf_resolve_rig "$S/city"
t_eq "rig dir override wins over site.toml" "$S/rig-env" "$BF_RIG_DIR"

GC_RIG=alpha GC_RIG_ROOT="$S/rig-env" bf_resolve_rig "$S/city"
t_eq "gc agent env" "$S/rig-env" "$BF_RIG_DIR"
t_eq "gc agent env name" "alpha" "$BF_RIG_NAME"

# Two bound rigs: ambiguous unless BULLETFARM_RIG picks one.
site '[[rig]]' 'name = "alpha"' "path = \"$S/rig-a\"" '' '[[rig]]' "name = 'beta'" "path = '$S/rig-b' # trailing comment"
t_status "two rigs are ambiguous" 1 "$BASH" -c ". '$T_ROOT/lib/rig-dir.sh'; bf_resolve_rig '$S/city'"
t_contains "lists the rigs" "alpha beta" "$T_OUT"
t_contains "says how to choose" "BULLETFARM_RIG" "$T_OUT"
BULLETFARM_RIG=beta bf_resolve_rig "$S/city"
t_eq "BULLETFARM_RIG picks; single quotes and comments parsed" "$S/rig-b" "$BF_RIG_DIR"
# A rig chosen by directory (`--rig <path>`): the rig bound there, even via a symlink.
ln -s "$S/rig-b" "$S/link-b"
BULLETFARM_RIG_DIR="$S/link-b" bf_resolve_rig "$S/city"
t_eq "rig dir picks the bound rig's name" "beta" "$BF_RIG_NAME"
t_eq "bf_rig_at_dir" "alpha" "$(bf_rig_at_dir "$S/city" "$S/rig-a")"
t_status "bf_rig_at_dir with no rig there" 1 bf_rig_at_dir "$S/city" "$S/rig-env"
GC_RIG=alpha BULLETFARM_RIG_DIR="$S/rig-b" bf_resolve_rig "$S/city"
t_eq "rig dir beats gc's rig" "beta" "$BF_RIG_NAME"

# Forge: environment, then the rig's settings, then the origin remote.
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
site '[[rig]]' 'name = "alpha"' "path = \"$S/rig-a\""
git -C "$S/rig-a" init -q
git -C "$S/rig-a" remote add origin "$S/bare.git"
bf_resolve_rig "$S/city" && bf_rig_forge
t_eq "local origin shows no repository" "" "$BF_FORGE_REPOSITORY"
t_status "missing forge is named" 1 bf_rig_forge_check
t_contains "names the forge setting" "set rig.alpha.forge to github or gitlab in $S/city/.gc/bulletfarm.conf" "$T_OUT"
conf="$S/city/.gc/bulletfarm.conf"
git config --file "$conf" rig.alpha.forge gitlab
bf_resolve_rig "$S/city" && bf_rig_forge
t_status "missing repository is named" 1 bf_rig_forge_check
t_contains "names the repository setting" "set rig.alpha.repository to owner/name (GitHub) or group[/subgroup]/project (GitLab) in $conf" "$T_OUT"
git config --file "$conf" rig.alpha.repo example-group/tools/widgets
git config --file "$conf" rig.alpha.host gitlab.example.invalid
bf_resolve_rig "$S/city" && bf_rig_forge
t_eq "repo key read" example-group/tools/widgets "$BF_FORGE_REPOSITORY"
t_eq "host from settings" gitlab.example.invalid "$BF_FORGE_HOSTNAME"
t_status "settings are usable" 0 bf_rig_forge_check
git config --file "$conf" rig.alpha.repository example-group/widgets
bf_resolve_rig "$S/city" && bf_rig_forge
t_eq "repository key wins over repo" example-group/widgets "$BF_FORGE_REPOSITORY"
BULLETFARM_FORGE_REPO=example-org/other bf_resolve_rig "$S/city" && bf_rig_forge
t_eq "environment wins over settings" example-org/other "$BF_FORGE_REPOSITORY"
t_status "GitHub repository shape" 1 bf_rig_forge_check github example-group/tools/widgets ''
t_contains "names the bad value" "rig.alpha.repository must be owner/name" "$T_OUT"
t_status "host shape" 1 bf_rig_forge_check gitlab example-group/widgets 'https://host/'
t_contains "names the host setting" "rig.alpha.host must be a host name" "$T_OUT"
git -C "$S/rig-a" remote set-url origin git@github.com:example-org/widgets.git
rm -f "$conf"
bf_resolve_rig "$S/city" && bf_rig_forge
t_eq "origin forge" github "$BF_FORGE_KIND"
t_eq "origin repository" example-org/widgets "$BF_FORGE_REPOSITORY"
t_eq "origin host" github.com "$BF_FORGE_HOSTNAME"

# Failures.
site 'workspace_name = "c"'
t_status "no rig bound" 1 "$BASH" -c ". '$T_ROOT/lib/rig-dir.sh'; bf_resolve_rig '$S/city'"
t_contains "suggests gc rig add" "gc rig add" "$T_OUT"
site '[[rig]]' 'name = "alpha"'
t_status "rig without a path" 1 env BULLETFARM_RIG=alpha "$BASH" -c ". '$T_ROOT/lib/rig-dir.sh'; bf_resolve_rig '$S/city'"
t_contains "names the rig" "rig 'alpha' has no path" "$T_OUT"
site '[[rig]]' 'name = "alpha"' "path = \"$S/gone\""
t_status "bound path missing" 1 "$BASH" -c ". '$T_ROOT/lib/rig-dir.sh'; bf_resolve_rig '$S/city'"
t_contains "says it does not exist" "does not exist" "$T_OUT"
rm -f "$S/city/.gc/site.toml"
t_status "no site.toml at all" 1 "$BASH" -c ". '$T_ROOT/lib/rig-dir.sh'; bf_resolve_rig '$S/city'"
# A failed resolution leaves no guessed directory behind.
BF_RIG_DIR=""
BULLETFARM_RIG=x bf_resolve_rig "$S/city" 2>/dev/null
t_eq "failure returns 1" "1" "$?"
t_eq "no guessed rig dir" "" "$BF_RIG_DIR"

t_done
