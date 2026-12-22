# Exercise the operator entry point with gc and bd replaced by local stubs.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
mkdir -p "$S/bin"
git init -q "$S/rig"
printf 'existing/\n.gc/' > "$S/rig/.gitignore"
cat > "$S/bin/gc" <<'STUB'
#!/bin/sh
if [ "$1" = --city ]; then cd "$2" || exit 1; shift 2; fi
case "$1 $2" in
  'version ') echo '1.5.1' ;;
  'init --file')
    for city do :; done
    mkdir -p "$city/.beads"
    touch "$city/.beads/config.yaml" ;;
  'rig list')
    [ "$3" = --json ] && echo '{"rigs":[{"name":"widget"},{"name":"extra"}]}' || echo 'widget extra' ;;
  'rig remove')
    [ "$3" = extra ] || exit 1
    # This test binds extra last, so its entry runs to EOF.
    sed '/name = "extra"/,$d' .gc/site.toml > .gc/site.next
    mv -f .gc/site.next .gc/site.toml ;;
  'rig add')
    printf '%s\n' "$@" > .gc/rig-add.args
    # gc 1.5.1 derives a prefix from the name unless --prefix is given, and
    # refuses to adopt a store that has another one.
    case " $* " in
      *' --adopt --prefix wd '*) ;;
      *' --adopt '*) echo 'gc rig add: --adopt: rig already has bead prefix "wd"' >&2; exit 1 ;;
    esac
    mkdir -p "$3/.beads"
    touch "$3/.beads/config.yaml" "$3/.beads/metadata.json"
    printf '\n[[rig]]\nname = "%s"\npath = "%s"\n' "$5" "$3" >> .gc/site.toml ;;
esac
STUB
cat > "$S/bin/bd" <<'STUB'
#!/bin/sh
case "$1" in
  -C) echo 'wd' ;;
  version) echo 'bd version 1.3.4' ;;
esac
STUB
printf '#!/bin/sh\nexit "${BF_TEST_AUTH:-0}"\n' > "$S/bin/claude"
cp -f "$S/bin/claude" "$S/bin/codex"
printf '#!/bin/sh\n[ -z "${BF_TEST_NO_IDENTITY:-}" ] || exit 1\necho Demo\n' > "$S/bin/dolt"
for cli_name in gh glab; do
  cat > "$S/bin/$cli_name" <<'STUB'
#!/bin/sh
if [ "$1" = api ]; then
  [ -z "${BF_TEST_CALLS:-}" ] || echo "$*" >> "$BF_TEST_CALLS"
  if [ -n "${BF_TEST_REPO_DENIED:-}" ]; then
    printf 'HTTP/1.1 404 Not Found\n\n{}\n'; exit 1
  fi
  printf 'HTTP/1.1 200 OK\n\n{"full_name":"group/widget","default_branch":"main"}\n'; exit 0
fi
exit "${BF_TEST_AUTH:-0}"
STUB
done
chmod +x "$S/bin/"*
t_claude_trusts "$S/claude-config" "$S/rig" "$S/extra" "$S/named-rig"
unset BULLETFARM_INIT_YES BULLETFARM_HARNESS BULLETFARM_RUN_MODE BULLETFARM_DEFAULT_BRANCH BULLETFARM_FORGE_REPO GC_CITY GC_CITY_PATH
unset BULLETFARM_RIG BULLETFARM_RIG_DIR BULLETFARM_CITY_DIR BULLETFARM_WORKTREE_BASE BULLETFARM_FORGE
wizard() {
  printf '\n\nwidget\nrelease\n%s\ngitlab\nteam/group/widget\nclaude\nautomatic\n%s\n' "$2" "$3" |
    PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" --city "$S/$1" --rig "$S/rig" init
}
t_status "decline" 1 wizard city "$S/custom base" no
t_contains "summary before approval" "Run mode:       automatic" "$T_OUT"
t_contains "with Claude Code's trust in the rig" "Claude Code:    trusts this repository" "$T_OUT"
BF_TEST_NO_IDENTITY=1 t_status "Dolt without an author identity" 1 wizard no-identity "$S/custom base" yes
t_contains "says how to set one" 'dolt config --global --add user.name' "$T_OUT"
t_eq "and creates nothing, so setup can run again" "no" "$([ -e "$S/no-identity" ] && echo yes || echo no)"
t_status "create.sh checks it too" 1 env BF_TEST_NO_IDENTITY=1 PATH="$S/bin:$PATH" \
  "$T_ROOT/city/create.sh" --city "$S/no-identity" --rig-name widget --rig-path "$S/rig"
t_eq "before it writes anything" "no" "$([ -e "$S/no-identity" ] && echo yes || echo no)"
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
t_eq "the city takes its directory's name" 'workspace_name = "city"' "$(grep '^workspace_name' "$S/city/.gc/site.toml")"
git init -q "$S/named-rig"
t_status "init takes a city name" 0 env PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" init --yes --allow-temporary \
  --city "$S/named/widget" --city-name works --rig-path "$S/named-rig" --rig-name widget --repo example/widget
t_contains "the summary shows it" "City:           works (" "$T_OUT"
t_eq "the city has it" 'workspace_name = "works"' "$(grep '^workspace_name' "$S/named/widget/.gc/site.toml")"
t_status "a bad city name" 2 env PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" init --yes --allow-temporary \
  --city "$S/named/other" --city-name 'a b' --rig-path "$S/named-rig" --rig-name widget --repo example/widget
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
t_status "a temporary city directory" 2 env BULLETFARM_ALLOW_TEMPORARY=0 PATH="$S/bin:$PATH" \
  "$T_ROOT/bin/bulletfarm" init --yes --city "$S/temporary" --rig-path "$S/rig" --repo example/widget
t_contains "says how to insist" "--allow-temporary" "$T_OUT"
mkdir -p "$S/unfinished/.gc/bulletfarm"; touch "$S/unfinished/city.toml" "$S/unfinished/.gc/bulletfarm/setup-unfinished"
t_status "init starts an unfinished city over" 0 cli --yes --city "$S/unfinished" --rig-path "$S/rig" --repo example/widget
t_eq "and finishes it" "no" "$([ -e "$S/unfinished/.gc/bulletfarm/setup-unfinished" ] && echo yes || echo no)"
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
# Trusting the rig's folder is the operator's to do: setup says so before it
# starts, preflight fails on it, and Claude Code's file stays as it is.
git init -q "$S/new-rig"
trust_before="$(cat "$CLAUDE_CONFIG_DIR/.claude.json")"
t_status "a rig Claude Code does not trust" 1 cli --yes --city "$S/untrusted" --rig-path "$S/new-rig" --repo example/widget
t_contains "the summary says so, with the step" "Claude Code:    does not trust this repository yet, so agents cannot start; if you trust this repository, run cd '$S/new-rig' && claude, choose 'Yes, I trust this folder'" "$T_OUT"
t_contains "and preflight fails" "FAIL  claude-trust" "$T_OUT"
t_eq "nobody gave the consent" "$trust_before" "$(cat "$CLAUDE_CONFIG_DIR/.claude.json")"
t_status "a Codex city does not ask" 0 cli --yes --city "$S/codex" --rig-path "$S/new-rig" --rig-name coded --repo example/widget --harness codex
t_not_contains "about Claude Code" "Claude Code:" "$T_OUT"
t_eq "ignores are idempotent" 1 "$(grep -Fxc '/.claude/' "$S/rig/.gitignore")"
git init -q "$S/extra"
t_status "explicit unbound path cannot select the only rig" 1 env PATH="$S/bin:$PATH" \
  "$T_ROOT/bin/bulletfarm" --city "$S/city" --rig "$S/extra" preflight
t_contains "unbound path is identified" "no rig is bound at $S/extra" "$T_OUT"
rig_cli() { PATH="$S/bin:$PATH" "$T_ROOT/bin/bulletfarm" --city "$S/city" rig "$@" </dev/null; }
# An automation saved while the city had one rig names none. Binding a second
# rig names the first in it, so it keeps running.
mkdir -p "$S/city/orders"
printf '[order]\ntrigger = "cooldown"\ninterval = "5m"\nexec = "gc bulletfarm qa-sweep qa-widget"\nenabled = true\n\n[qa]\nforge = "gitlab"\nrepository = "team/group/widget"\n' \
  > "$S/city/orders/qa-widget.toml"
t_status "add a second rig" 0 rig_cli add "$S/extra" --yes --repo example/extra
t_contains "agents of the new rig get nothing from above its worktrees" "$S/city/worktrees/extra/CLAUDE.md" "$(jq -r '.claudeMdExcludes[]' "$S/city/.claude/settings.json")"
t_contains "nor those of the first, whose worktree base init was given" "$S/custom base/CLAUDE.md" "$(jq -r '.claudeMdExcludes[]' "$S/city/.claude/settings.json")"
t_eq "existing automations name the first rig" widget "$("$BASH" "$T_ROOT/lib/qa-orders.sh" json "$S/city/orders/qa-widget.toml" | jq -r .rig)"
t_status "list selects gc JSON mode" 0 rig_cli list --json
t_eq "list is a JSON document" "extra" "$(jq -r '.rigs[1].name' <<< "$T_OUT")"
t_status "plain list" 0 rig_cli list
t_contains "plain list result" widget "$T_OUT"
cfg="$S/city/.gc/bulletfarm.conf"
t_eq "add preserves existing defaults" release "$(git config --file "$cfg" rig.widget.defaultBranch)"
t_eq "second rig has own defaults" example/extra "$(git config --file "$cfg" rig.extra.repository)"
t_status "same path cannot be bound twice" 2 rig_cli add "$S/extra" --name again --yes --repo example/extra
t_status "removal requires selection" 2 rig_cli remove
t_status "unknown selector cannot detach a rig" 2 rig_cli remove --rig "$S"
t_status "failed removal preserves settings" 1 rig_cli remove widget
t_eq "first binding still present" release "$(git config --file "$cfg" rig.widget.defaultBranch)"
mkdir -p "$S/city/worktrees/extra"
touch "$S/city/worktrees/extra/keep" "$S/extra/keep"
t_status "detach by selected path" 0 rig_cli remove --rig "$S/extra"
t_eq "detaching leaves checkout and worktrees" yes "$([ -f "$S/extra/keep" ] && [ -f "$S/city/worktrees/extra/keep" ] && echo yes)"
t_eq "detaching retains bead store" yes "$([ -f "$S/extra/.beads/config.yaml" ] && echo yes)"
t_status "removed settings" 1 git config --file "$cfg" --get rig.extra.repository
t_eq "other settings survive removal" release "$(git config --file "$cfg" rig.widget.defaultBranch)"
t_status "reattach using original store" 0 rig_cli add "$S/extra" --yes --repo example/extra
t_contains "gc adopts instead of creating the store" "--adopt" "$(cat "$S/city/.gc/rig-add.args")"
t_contains "adopt reads stored prefix" 'issue-prefix: "wd"' "$(cat "$S/extra/.beads/config.yaml")"
t_contains "gc is told the stored prefix" "$(printf '%s\n' --prefix wd)" "$(cat "$S/city/.gc/rig-add.args")"
# A city that was lost: create.sh binds the surviving store to a new one, whose
# requested or derived prefix may differ from the store's.
t_status "a new city adopts the rig's existing store" 0 env PATH="$S/bin:$PATH" \
  "$BASH" "$T_ROOT/city/create.sh" --city "$S/recovered" --rig-name gadget --rig-path "$S/extra"
t_contains "the new city keeps the store's prefix" "$(printf '%s\n' --prefix wd)" "$(cat "$S/recovered/.gc/rig-add.args")"
t_contains "and says so" "keeping the prefix wd of the existing rig store" "$T_OUT"
git -C "$S/rig" remote add origin ssh://git@gitlab.example.org:2222/group/subgroup/widget.git
t_status "auto-detect origin in scripted setup" 0 env PATH="$S/bin:$PATH" BF_TEST_CALLS="$S/calls" \
  "$T_ROOT/bin/bulletfarm" init --yes --city "$S/detected" --rig-path "$S/rig"
cfg="$S/detected/.gc/bulletfarm.conf"
t_eq "host inferred without SSH port" gitlab.example.org "$(git config --file "$cfg" rig.rig.host)"
t_eq "GitLab inferred" gitlab "$(git config --file "$cfg" rig.rig.forge)"
t_eq "nested namespace inferred" group/subgroup/widget "$(git config --file "$cfg" rig.rig.repository)"
t_contains "metadata read on selected host" "--hostname gitlab.example.org projects/group%2Fsubgroup%2Fwidget" "$(cat "$S/calls")"
git -C "$S/rig" remote set-url origin https://sample-credential@github.example.test/group/widget.git
t_status "unreadable repo stops setup" 1 env BF_TEST_REPO_DENIED=1 PATH="$S/bin:$PATH" \
  "$T_ROOT/bin/bulletfarm" init --yes --city "$S/denied" --rig-path "$S/rig"
t_eq "refusal does not create city" no "$([ -e "$S/denied" ] && echo yes || echo no)"
t_not_contains "URL credentials never enter output" "sample-credential" "$T_OUT"
git -C "$S/rig" remote set-url origin git@github.com:group/widget.git
t_status "SCP origin and explicit repository override" 0 cli --yes --city "$S/override" --rig-path "$S/rig" --repo newer/widget
t_eq "override wins" newer/widget "$(git config --file "$S/override/.gc/bulletfarm.conf" rig.rig.repository)"
# An https origin: setup makes the forge CLI's login the rig's git credentials,
# which the gc supervisor's push can use (docs/forge.md, "Push credentials").
git -C "$S/rig" remote set-url origin https://github.com/group/widget.git
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1  # the operator's own helpers stay out
git config --file "$GIT_CONFIG_GLOBAL" credential.helper osxkeychain
creds_cli() { GH_CONFIG_DIR="$S/operator-gh" cli "$@"; }
t_status "https origin gets the forge CLI's credential helper" 0 creds_cli --yes --city "$S/creds" --rig-path "$S/rig"
t_contains "summary names the helper" 'Git push:       !gh auth git-credential for github.com (rig-local)' "$T_OUT"
t_contains "summary names the forge login" "Forge login:    $S/operator-gh" "$T_OUT"
t_eq "setup records where gh keeps its login, for gates" "$S/operator-gh" \
  "$(git config --file "$S/creds/.gc/bulletfarm.conf" rig.rig.forgeConfigDir)"
t_eq "rig-local helper replaces the others" "$(printf '\n!gh auth git-credential')" \
  "$(git -C "$S/rig" config --local --get-all credential.https://github.com.helper)"
t_status "a configured helper is kept" 0 cli --yes --city "$S/creds-again" --rig-path "$S/rig"
t_contains "and not offered again" 'Git push:       !gh auth git-credential for github.com (already configured)' "$T_OUT"
t_done
