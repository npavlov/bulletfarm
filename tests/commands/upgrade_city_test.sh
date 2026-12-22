# Contract: a city keeps working across an upgrade of Bullet Farm (bf-1rk.4.4).
# New cities name the installation's path that upgrades keep; upgrade-city
# moves an older city there, with the gate scripts of its runs, and refuses
# while a run is in flight. gc, bd and the CLIs are stubs.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
unset BULLETFARM_CITY_DIR BULLETFARM_RIG BULLETFARM_RIG_DIR GC_CITY GC_CITY_PATH GC_PACK_DIR GC_RIG GC_BIN BULLETFARM_CC_BIN

# install ROOT BUILD VERSION — a pack as tools/install.sh leaves it, current.
install() {
  mkdir -p "$1/libexec/bulletfarm/$2"
  (cd "$T_ROOT" && tar -cf - pack.toml agents bin city commands lib orders) | tar -xf - -C "$1/libexec/bulletfarm/$2"
  sed "s/^version = .*/version = \"$3\"/" "$T_ROOT/pack.toml" > "$1/libexec/bulletfarm/$2/pack.toml"
  ln -sfn "$2" "$1/libexec/bulletfarm/current"
}
# The state of the city's gc: it answers only while the city's pack exists.
mkdir -p "$S/bin"
cat > "$S/bin/gc" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$BF_STUB_LOG"
[ "$1" = version ] && { echo 1.5.1; exit; }
if [ "$1" = reload ]; then [ -z "${FAKE_STOPPED:-}" ]; exit; fi
source="$(sed -n '/^\[imports.bulletfarm\]/,$s/^source = "\(.*\)"$/\1/p' "$2/pack.toml" | head -n 1)"
[ -f "$source/pack.toml" ] || { echo 'gc bd: loading config: city import "bulletfarm"' >&2; exit 1; }
case " $* " in
  *' --has-metadata-key gc.formula_name '*) cat "$FAKE_WORKFLOWS" ;;
  *' bd '*) echo '[]' ;;
esac
exit 0
STUB
for cli in bd claude gh; do printf '#!/bin/sh\necho "1.3.4"\n' > "$S/bin/$cli"; done
chmod +x "$S/bin/"*
export PATH="$S/bin:$PATH" BF_STUB_LOG="$S/gc.log" FAKE_WORKFLOWS="$S/workflows.json"
: > "$BF_STUB_LOG"; echo '[]' > "$FAKE_WORKFLOWS"
git init -q "$S/rig" || exit 1

# --- a new city names the path upgrades keep -----------------------------------
install "$S/local" build.one 0.1.0
"$S/local/libexec/bulletfarm/current/city/create.sh" --render-only --city "$S/new" --rig-name demo --rig-path "$S/rig" >/dev/null || exit 1
t_contains "an archive installation" "source = \"$S/local/libexec/bulletfarm/current\"" "$(cat "$S/new/pack.toml")"
keg="$S/brew/Cellar/bulletfarm/0.1.0"
install "$keg" build.one 0.1.0
mkdir -p "$S/brew/opt"; ln -sfn ../Cellar/bulletfarm/0.1.0 "$S/brew/opt/bulletfarm"
stable="$S/brew/opt/bulletfarm/libexec/bulletfarm/current"
"$keg/libexec/bulletfarm/current/city/create.sh" --render-only --city "$S/brewed" --rig-name demo --rig-path "$S/rig" >/dev/null || exit 1
t_contains "a Homebrew installation" "source = \"$stable\"" "$(cat "$S/brewed/pack.toml")"
gate="$(/bin/bash "$keg/libexec/bulletfarm/build.one/lib/unit-gate.sh" install "$S/brewed" demo "$S/rig" "$S/trees")"
t_contains "a gate of that city names it too" "exec /bin/bash $stable/lib/unit-gate.sh check" "$(cat "$gate")"
t_eq "the versioned path is in no gate" "" "$(grep -F Cellar "$gate")"

# --- an older city names one version; brew upgrade removes it --------------------
city="$S/old city"
old="$keg/libexec/bulletfarm/build.one"
"$old/city/create.sh" --render-only --city "$S/oldcity" --rig-name demo --rig-path "$S/rig" >/dev/null && mv "$S/oldcity" "$city" || exit 1
cat > "$city/pack.toml" <<EOF
[pack]
name = "old"
schema = 2

[imports.bd]
source = "https://example.invalid/bd"

[imports.bulletfarm]
source = "$old"

[imports.core]
source = "https://example.invalid/core"
EOF
grep -v '^#' "$city/city.toml" | sed '/^\[orders\]/,/^skip/d' > "$S/city.toml" && mv -f "$S/city.toml" "$city/city.toml"
mkdir -p "$city/.gc/bulletfarm/unit-gates" "$city/.gc/bulletfarm/qa-gates/demo"
printf '#!/bin/bash\nexport BULLETFARM_CC_BIN=%s/bin/bulletfarm-cc\nexec /bin/bash %s/lib/unit-gate.sh check\n' "$old" "$old" > "$city/.gc/bulletfarm/unit-gates/demo.sh"
printf '#!/bin/bash\nexec /bin/bash %s/commands/qa/gate.sh check\n' "$S/brew/Cellar/bulletfarm/0.0.9/libexec/bulletfarm/build.zero" > "$city/.gc/bulletfarm/qa-gates/demo/q.sh"
chmod 700 "$city/.gc/bulletfarm/unit-gates/demo.sh"
bf="$S/brew/opt/bulletfarm/libexec/bulletfarm/current/bin/bulletfarm"
upgrade() { "$bf" --city "$city" upgrade-city "$@"; }

t_status "before the upgrade: pinned to one version" 1 upgrade --check --json
t_eq "the check names both packs" "pinned|$old|0.1.0|$stable" "$(jq -r '[.packState,.source,.version,.installed]|join("|")' <<< "$T_OUT")"
t_status "doctor fails" 1 "$bf" --city "$city" doctor --json
t_contains "doctor names the problem and the command" "run bulletfarm --city '$city' upgrade-city" "$(jq -r '.checks[]|select(.name=="city-pack")|.fix' <<< "$T_OUT")"
t_contains "preflight warns, since runs still work there" "ok    city-pack        $city/pack.toml names version 0.1.0 by its own directory" "$("$bf" --city "$city" preflight)"

# A run in flight: refuse with its ID and the reason, and change nothing.
echo '[{"id":"w1","status":"open","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-unit","gc.var.run_id":"demo-run"}},
  {"id":"w2","status":"closed","metadata":{"gc.kind":"workflow","gc.formula_name":"bulletfarm-unit","gc.var.run_id":"demo-done"}},
  {"id":"w3","status":"open","metadata":{"gc.kind":"workflow","gc.formula_name":"mol-other"}}]' > "$FAKE_WORKFLOWS"
before="$(cat "$city/pack.toml" "$city/city.toml" "$city/.gc/bulletfarm/unit-gates/demo.sh")"
t_status "a run in flight" 1 upgrade
t_contains "is named, and only it" "runs in flight: demo-run. Changing the pack restarts their agents" "$T_OUT"
t_contains "with the way to insist" "pass --force" "$T_OUT"
t_eq "nothing changed" "$before" "$(cat "$city/pack.toml" "$city/city.toml" "$city/.gc/bulletfarm/unit-gates/demo.sh")"
t_eq "no lock left" no "$([ -e "$city/.bulletfarm-init.lock" ] && echo yes || echo no)"

# brew upgrade: the new keg, opt moves, the old keg goes.
install "$S/brew/Cellar/bulletfarm/0.2.0" build.two 0.2.0
ln -sfn ../Cellar/bulletfarm/0.2.0 "$S/brew/opt/bulletfarm"
rm -rf "$keg"
t_eq "a city made with the stable path follows" 0.2.0 "$("$bf" --city "$S/brewed" upgrade-city --check --json | jq -r 'select(.packState == "current").version')"
t_status "the older city lost its pack" 1 upgrade --check --json
t_eq "which the check says" missing "$(jq -r .packState <<< "$T_OUT")"
t_status "preflight says so and stops" 1 "$bf" --city "$city" preflight
t_contains "with the reason" "which is not there (an upgrade removes the old version), so gc cannot load this city" "$T_OUT"

# Nothing works in that city, so a run in flight is no reason to refuse.
t_status "the move; preflight is not ready with these stubs" 1 upgrade --json
t_eq "moved" "current|$stable|0.2.0|false" "$(jq -r '[.packState,.source,.version,(.ready|tostring)]|join("|")' <<< "$T_OUT")"
t_contains "the runs that were in flight are named" "demo-run" "$(jq -r '.next|join(" ")' <<< "$T_OUT")"
t_eq "preflight ran for the rig" true "$(jq '.checks|length > 0 and all(.ok|not)' <<< "$T_OUT")"
t_contains "the running city reloads" "reload $city" "$(cat "$BF_STUB_LOG")"
t_eq "only the bulletfarm import changed" "https://example.invalid/bd|$stable|https://example.invalid/core" \
  "$(sed -n 's/^source = "\(.*\)"$/\1/p' "$city/pack.toml" | tr '\n' '|' | sed 's/|$//')"
t_eq "gates name the installed pack" "export BULLETFARM_CC_BIN=$stable/bin/bulletfarm-cc
exec /bin/bash $stable/lib/unit-gate.sh check" "$(sed 1,2d "$city/.gc/bulletfarm/unit-gates/demo.sh")"
t_contains "and get the line that gives them the operator's tools" "bf_gate_path <" "$(sed -n 2p "$city/.gc/bulletfarm/unit-gates/demo.sh")"
t_contains "from the PATH of this shell" "$S/bin:" "$(cat "$city/.gc/bulletfarm/gate-path")"
t_eq "and stay executable" yes "$([ -x "$city/.gc/bulletfarm/unit-gates/demo.sh" ] && echo yes)"
t_contains "also one of a version removed earlier" "exec /bin/bash $stable/commands/qa/gate.sh check" "$(cat "$city/.gc/bulletfarm/qa-gates/demo/q.sh")"
skips() { sed -n '/^\[orders\]/,/^\]/p' "$1" | sed -n 's/^  "\(.*\)",$/\1/p' | tr '\n' ' '; }
every="mol-dog-stale-db gate-sweep dolt-health mol-dog-doctor order-tracking-sweep nudge-mail-sweep cross-rig-deps spawn-storm-detect "
t_eq "gc's orders the city has no use for are off" "$every" "$(skips "$city/city.toml")"
t_status "repeated with the run in flight: refused" 1 upgrade
t_status "or forced" 1 upgrade --force --json
t_eq "with nothing to change but the reload" "the running city loaded the pack" "$(jq -r '.changes|join("|")' <<< "$T_OUT")"
t_status "a stopped city" 1 env FAKE_STOPPED=1 "$bf" --city "$city" upgrade-city --force
t_contains "is named in what comes next" "start the city: gc start '$city'" "$T_OUT"
# The table 0.1.0 wrote gets the new list; what else stands there stays.
sed '/^\[orders\]/,/^\]/d' "$city/city.toml" > "$S/bare"
printf '\n# gc'"'"'s own order mol-dog-stale-db starts a model session\n# every four hours.\n[orders]\nskip = ["mol-dog-stale-db"]\nmax_timeout = "60s"\n' | cat "$S/bare" - > "$city/city.toml"
t_status "a city of 0.1.0" 1 upgrade --force
t_eq "gets the longer list" "$every" "$(skips "$city/city.toml")"
t_eq "in place of the old one" "1|max_timeout = \"60s\"|0" \
  "$(grep -c '^\[orders\]' "$city/city.toml")|$(grep '^max_timeout' "$city/city.toml")|$(grep -c 'starts a model session$' "$city/city.toml")"
printf '\n[orders]\nmax_timeout = "60s"\n' | cat "$S/bare" - > "$S/c" && cp -f "$S/c" "$city/city.toml"
t_status "an operator's own [orders] table" 1 upgrade --force
t_contains "is left alone and named" 'add skip = ["mol-dog-stale-db", "gate-sweep"' "$T_OUT"
t_eq "unchanged" "" "$(diff "$S/c" "$city/city.toml")"

# Model tiers of an older city (bf-1rk.3.60) and its missing agent settings
# (bf-1rk.3.43).
sed -e '/value = "strong"/s/claude-opus-5-6/claude-fable-5-2/' -e '/value = "cheap"/s/claude-sonnet-5-6/my-model/' "$T_ROOT/city/providers.toml" > "$city/providers.toml"
printf '{"claudeMdExcludes":["/mine/**"],"theme":"dark"}\n' > "$city/.claude/settings.json"
upgrade --check --json > "$S/tiers.json"
t_eq "the check lists tiers unlike the defaults" "strong|claude-fable-5-2|claude-opus-5-6|false cheap|my-model|claude-sonnet-5-6|true" \
  "$(jq -r '[.tiers[]|[.tier,.model,.defaultModel,(.own|tostring)]|join("|")]|join(" ")' "$S/tiers.json")"
t_contains "the check says so in words" "claude strong is claude-fable-5-2 high, an earlier default, now claude-opus-5-6 high" "$(upgrade --check)"
cp -f "$city/providers.toml" "$S/tiers.before"
upgrade --force --json > "$S/upgrade.json"
t_contains "an upgrade offers to move them" "upgrade-city --apply-tiers" "$(jq -r '.next|join(" ")' "$S/upgrade.json")"
t_eq "and does not by itself" "" "$(diff "$S/tiers.before" "$city/providers.toml")"
t_contains "it keeps outside instruction files from agents" "keeps instruction files outside the rig" "$(jq -r '.changes|join(" ")' "$S/upgrade.json")"
t_eq "beside the operator's own settings" 'dark|/mine/**' "$(jq -r '"\(.theme)|\(.claudeMdExcludes[0])"' "$city/.claude/settings.json")"
upgrade --force --apply-tiers --json > "$S/upgrade.json"
t_contains "asked to, it moves the earlier default" "claude strong is claude-opus-5-6 high (was claude-fable-5-2 high)" "$(jq -r '.changes|join(" ")' "$S/upgrade.json")"
t_eq "and only that one" "$(sed 's/claude-fable-5-2/claude-opus-5-6/' "$S/tiers.before")" "$(cat "$city/providers.toml")"
t_not_contains "nothing is offered for the operator's own choice" "--apply-tiers" "$(jq -r '.next|join(" ")' "$S/upgrade.json")"
t_status "a check that would change something" 2 upgrade --check --apply-tiers
t_status "unknown argument" 2 upgrade --frob
t_status "a city in a checkout's hands is fine" 0 "$bf" --city "$S/new" upgrade-city --check
t_done
