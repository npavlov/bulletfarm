# Contract: cleanup removes a checkout whose only leftovers are git-ignored
# files the profile's own commands produced, as seen while they ran, whoever
# started them. An ignored file of any other origin, or one changed since,
# keeps the checkout and is named. The project and its commands are invented.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
S="$T_SCRATCH"
city="$S/city"; rig="$S/rig"; base="$S/trees"
mkdir -p "$city/.gc/bulletfarm/profiles/demo" "$rig/.bulletfarm" "$base" "$S/bin"
# No operator terminal is open unless the test opens one.
printf '#!/bin/sh\n[ -f "%s/terminal" ] && [ "$3" = "$(cat "%s/terminal")" ]\n' "$S" "$S" > "$S/bin/tmux"
chmod +x "$S/bin/tmux"
export PATH="$S/bin:$PATH" GIT_CONFIG_GLOBAL="$S/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Example && git config --global user.email fixture@example.invalid

git init -q --bare "$S/origin" && git init -q -b main "$rig" || exit 1
cat > "$rig/fetch.sh" <<'SH'
# Like a clean dependency install: empties the directory and fills it again.
mkdir -p deps && rm -rf deps/* deps/.lock
mkdir deps/left deps/right && echo left > deps/left/index && echo right > deps/right/index && echo lock > deps/.lock
SH
cat > "$rig/build.sh" <<'SH'
mkdir -p out && echo "app $(date +%s) $$" > out/app
[ -f out/styles ] || echo styles > out/styles
SH
cat > "$rig/check.sh" <<'SH'
echo "report $$" > "report with space.log"
[ ! -f local.db ] || echo row >> local.db
[ ! -f .settings.old ] || mv .settings.old .settings.bak
[ -z "${BF_TEST_FAIL:-}" ]
SH
printf '%s\n' /deps/ /out/ '*.log' local.db '.settings*' > "$rig/.gitignore"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ninstall="sh fetch.sh"\nbuild="sh build.sh"\ntest="sh check.sh"\n[final_checks.whole]\ncommand="echo whole > whole.log"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm Start && git -C "$rig" remote add origin "$S/origin" && git -C "$rig" push -q origin main || exit 1
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
start="$(git -C "$rig" rev-parse HEAD)"

fresh() { # RUN — a new run checkout in $tree
  run="$1"
  tree="$(bf_worktree_run "$rig" "$base" "$run" main "$start" 2>/dev/null)" || exit 1
}
checks() { bash "$T_ROOT/lib/profile.sh" run-checks "$city" demo "$tree"; }
reason() { bf_worktree_kept_reason "$rig" "$tree" "bulletfarm/run-$run"; }

fresh plain
t_status 'the checks run' 0 checks
t_status 'their output is there' 0 test -f "$tree/report with space.log"
t_status 'final checks run' 0 bash "$T_ROOT/lib/profile.sh" final-checks run "$city" demo "$tree"
t_status 'the checks run again over their own output' 0 checks
t_status 'nothing holds the checkout' 0 reason
t_status 'it is removed' 0 bf_worktree_remove "$rig" "$base" plain
t_status 'and gone' 1 test -e "$tree"

fresh failed
t_status 'a failing command' 1 env BF_TEST_FAIL=1 bash "$T_ROOT/lib/profile.sh" run-checks "$city" demo "$tree"
t_status 'leaves output that holds nothing either' 0 reason

fresh installed
t_status 'install runs by itself' 0 bash "$T_ROOT/lib/profile.sh" run-install "$city" demo "$tree"
t_eq 'only install' '["install"]' "$(jq -c 'map(.name)' <<< "$T_OUT")"
t_status 'and is recorded' 0 reason

fresh by-hand
(cd "$tree" && sh fetch.sh)
t_status 'an install nobody recorded holds the checkout' 1 reason
t_contains 'as one directory' "deps/ (3 files, such as deps/.lock)" "$T_OUT"
t_status 'the checks install again' 0 checks
t_status 'and own the directory they refilled' 0 reason

fresh settings
echo 'token=example' > "$tree/.settings"
echo old > "$tree/.settings.old"
echo 'my rows' > "$tree/local.db"
t_status 'checks beside local files' 0 checks
t_status 'a local file holds the checkout' 1 reason
t_contains 'settings are named' '.settings, ' "$T_OUT"
t_contains 'a database the checks also wrote to is named' 'local.db' "$T_OUT"
t_contains 'a local file a command renamed is named' '.settings.bak' "$T_OUT"
t_not_contains 'build output is not' 'out/' "$T_OUT"
t_not_contains 'nor dependencies' 'deps/' "$T_OUT"
t_status 'cleanup keeps it' 1 bf_worktree_remove "$rig" "$base" settings
t_contains 'and says what to do' "at $tree: " "$T_OUT"
t_eq 'the settings survive' 'token=example' "$(cat "$tree/.settings")"
rm -f "$tree/.settings" "$tree/.settings.bak" "$tree/local.db"
t_status 'once they are saved elsewhere the checkout goes' 0 bf_worktree_remove "$rig" "$base" settings

fresh notes
t_status 'checks before a note' 0 checks
echo 'remember this' > "$tree/out/notes"
t_status 'a note inside build output holds the checkout' 1 reason
t_contains 'by name' ': out/notes;' "$T_OUT"
rm -f "$tree/out/notes"
echo 'edited by hand' > "$tree/out/styles"
t_status 'so does build output edited afterwards' 1 reason
t_contains 'by its name' ': out/styles;' "$T_OUT"
t_status 'even when the checks run again' 0 checks
t_status 'without replacing it' 1 reason

fresh attended
path="$(cd "$tree" && pwd -P)"; key="$(printf '%s' "$path" | git hash-object --stdin)"
printf '=bulletfarm-attended-%s' "${key:0:12}" > "$S/terminal"
t_status 'checks while the operator has the terminal open' 0 checks
t_status 'claim no new file: it may be the operator'\''s' 1 reason
rm -f "$S/terminal"

fresh untracked
echo draft > "$tree/draft.txt"
t_status 'an untracked file holds the checkout' 1 reason
t_contains 'and is named' "local files remain at $tree: draft.txt; archive or commit" "$T_OUT"
t_done
