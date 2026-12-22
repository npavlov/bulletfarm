# Contract: commands/preflight/run.sh — one line per check, exit 0 when ready,
# 1 when any check fails, 2 when it cannot run. gc, bd, gh, glab and the
# harness CLIs are stubs on PATH, so the test needs none of them installed.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
PREFLIGHT="$T_ROOT/commands/preflight/run.sh"
# The operator's own git configuration (helpers, URL rewrites) stays out.
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1

# --- stubs ---------------------------------------------------------------------
mkdir -p "$S/bin"
cat > "$S/bin/gc" <<'EOF'
#!/bin/sh
[ "$1" = version ] && { echo "${FAKE_GC_VERSION:-1.5.1} (commit: 0000)"; exit 0; }
# `config show --json`: the resolved config, when the test provides one.
case " $* " in
  *" config show --json "*) [ -n "${FAKE_GC_CONFIG:-}" ] && cat "$FAKE_GC_CONFIG"; exit 0 ;;
  *" rig list --json "*) printf '{"rigs":[{"name":"city","hq":true},{"name":"widget","default_branch":"%s"}]}' "${FAKE_BRANCH-main}"; exit 0 ;;
  *" order list --json "*) printf '{"orders":[{"name":"%s","enabled":true}]}' "${FAKE_ORDER:-dolt-cleanup}"; exit 0 ;;
esac
for a in "$@"; do
  if [ "$a" = bd ]; then
    [ -n "${FAKE_STORE_DOWN:-}" ] && exit 1
    case "$*" in *dolt_remotes*) echo "${FAKE_REMOTES:-[]}"; exit 0 ;; esac
    echo '[]'; exit 0
  fi
done
exit 0
EOF
cat > "$S/bin/bd" <<'EOF'
#!/bin/sh
[ "$1" = version ] && { echo "bd version ${FAKE_BD_VERSION:-1.3.4} (test)"; exit 0; }
exit 0
EOF
# The forge CLIs run in the gate's environment, where only GC_* and BEADS_*
# variables pass: GC_TEST_AUTH_RC is the stub's answer. They record what they
# saw.
for cli in gh glab; do
  cat > "$S/bin/$cli" <<EOF
#!/bin/sh
echo "\$*" > "$S/$cli.args"
printf 'home=%s config=%s token=%s\n' "\$HOME" "\${GH_CONFIG_DIR:-\${GLAB_CONFIG_DIR:-none}}" "\${GH_TOKEN:-none}" > "$S/$cli.env"
exit \${GC_TEST_AUTH_RC:-0}
EOF
done
# git as preflight runs it, with an https transport that fails with the
# message in $S/push.error and records what it saw. git runs transports from
# its exec path: a copy of the real one whose git-remote-https is the fake.
real_git="$(command -v git)"
mkdir -p "$S/exec"
for f in "$("$real_git" --exec-path)"/*; do ln -s "$f" "$S/exec/"; done
rm -f "$S/exec/git-remote-https"
cat > "$S/exec/git-remote-https" <<EOF
#!/bin/sh
printf 'home=%s config=%s token=%s prompt=%s askpass=%s\n' "\$HOME" "\${GH_CONFIG_DIR:-none}" "\${GH_TOKEN:-none}" \
  "\$GIT_TERMINAL_PROMPT" "\${GIT_ASKPASS:-none}" > "$S/push.env"
cat "$S/push.error" >&2
exit 128
EOF
# A fetch from origin, which the tests give network URLs, reads $S/target.git.
cat > "$S/bin/git" <<EOF
#!/bin/bash
args=()
fetch=0
for arg in "\$@"; do
  [ "\$arg" = fetch ] && fetch=1
  [ "\$fetch:\$arg" = 1:origin ] && arg="$S/target.git"
  args+=("\$arg")
done
GIT_EXEC_PATH="$S/exec" exec "$real_git" "\${args[@]}"
EOF
chmod +x "$S/exec/git-remote-https"
cat > "$S/bin/claude" <<'EOF'
#!/bin/sh
[ "$*" = 'auth status' ] || exec /usr/bin/env ruby "$(dirname "$0")/../claude.rb" "$@"
echo 'private harness output'
exit "${FAKE_CLAUDE_AUTH_RC:-0}"
EOF
# Claude Code's memory loading, as far as preflight asks about it: files of the
# working directory and of every directory above it count as project files
# (checked with 2.1.355), claudeMdExcludes leaves files out, and hooks see each
# loaded file and may refuse the prompt. Without a refusal the model is asked.
cat > "$S/claude.rb" <<'EOF'
require 'json'
option = ->(name) { ARGV[ARGV.index(name) + 1] if ARGV.index(name) }
settings = JSON.parse(option['--settings'] || '{}')
hooks = ->(event) { (settings.dig('hooks', event) || []).flat_map { |entry| entry['hooks'].map { |hook| hook['command'] } } }
user = File.join(ENV['CLAUDE_CONFIG_DIR'], 'CLAUDE.md')
files = option['--setting-sources'] == 'project' ? [] : [[user, 'User']]
dir = Dir.pwd
until dir == '/'
  %w[CLAUDE.md .claude/CLAUDE.md].each { |name| files << [File.join(dir, name), 'Project'] }
  dir = File.dirname(dir)
end
files << [ENV['FAKE_CLAUDE_LOADS'], ENV['FAKE_CLAUDE_LOADS_TYPE'] || 'Project'] if ENV['FAKE_CLAUDE_LOADS']
files.each do |file, type|
  next unless file == ENV['FAKE_CLAUDE_LOADS'] || File.file?(file)
  next if (settings['claudeMdExcludes'] || []).any? { |pattern| File.fnmatch?(pattern, file, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
  hooks['InstructionsLoaded'].each do |command|
    IO.popen(['/bin/sh', '-c', command], 'w') { |io| io.write(JSON.generate('file_path' => file, 'memory_type' => type)) }
  end
end
plugins = [{'name' => 'agents', 'source' => 'agents@builtin'}] + ENV['FAKE_CLAUDE_PLUGINS'].to_s.split.map { |name| {'name' => name, 'source' => name} }
servers = ENV['FAKE_CLAUDE_MCP'].to_s.split.map { |name| {'name' => name, 'status' => 'pending'} }
puts JSON.generate('type' => 'system', 'subtype' => 'init', 'plugins' => plugins, 'mcp_servers' => servers)
exit if hooks['UserPromptSubmit'].any? { |command| system('/bin/sh', '-c', command); $?.exitstatus == 2 }
File.write(File.join(__dir__, 'model-calls'), "asked\n", mode: 'a')
EOF
printf '#!/bin/sh\nexit 0\n' > "$S/bin/codex"
chmod +x "$S/bin/"*
# jq reads gc's resolved config and Claude Code's settings.
jq_bin="$(command -v jq)" && ln -s "$jq_bin" "$S/bin/jq"
# The operator's Claude Code settings stay out: preflight reads these instead.
t_claude_trusts "$S/claude-config" "$S/rig"

# --- a city and a rig ------------------------------------------------------------
mkdir -p "$S/rig"
git -C "$S/rig" init -q
git -C "$S/rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m Seed
git -C "$S/rig" remote add origin git@github.com:example/widget.git
# Preflight pushes the rig's HEAD with --dry-run. Every forge URL this test
# gives origin pushes to a local bare repository instead of the network.
git init -q --bare "$S/remote.git"
git init -q --bare "$S/bare.git"
for url in git@github.com:example/widget.git https://forge.example.org/team/widget.git https://gitlab.example.org/team/widget.git; do
  git -C "$S/rig" config --add url."$S/remote.git".pushInsteadOf "$url"
done
"$BASH" "$T_ROOT/city/create.sh" --render-only --city "$S/city" --rig-name widget --rig-path "$S/rig" >/dev/null
# Gates look where the stubs are, not where this machine keeps the real CLIs.
printf '%s\n' "$S/bin:/usr/bin:/bin" > "$S/city/.gc/bulletfarm/gate-path"
mkdir -p "$S/city/.beads" "$S/rig/.beads"
printf 'issue-prefix: hq\ndolt.auto-commit: on\n' > "$S/city/.beads/config.yaml"
printf 'issue-prefix: widget\ndolt.auto-commit: on\n' > "$S/rig/.beads/config.yaml"
# A confirmed project profile, as bulletfarm profile approve leaves it.
mkdir -p "$S/rig/.bulletfarm" "$S/city/.gc/bulletfarm/profiles/widget"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\n' > "$S/rig/.bulletfarm/profile.toml"
git init -q --bare "$S/target.git"
git clone -q "$S/target.git" "$S/target" 2>/dev/null
# confirm_profile — confirm the rig's profile and commit it to origin's main.
confirm_profile() {
  ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$S/rig/.bulletfarm/profile.toml" > "$S/city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
  push_profile "$S/rig/.bulletfarm/profile.toml"
}
push_profile() {
  mkdir -p "$S/target/.bulletfarm" && cp -f "$1" "$S/target/.bulletfarm/profile.toml"
  git -C "$S/target" add -A && git -C "$S/target" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m Profile &&
    git -C "$S/target" push -q origin HEAD:refs/heads/main
}
confirm_profile || exit 1

run_preflight() {
  # run_preflight [VAR=value...] — preflight with stubs first on PATH.
  env -u GC_CITY -u GC_CITY_PATH -u GC_PACK_DIR -u GC_BIN -u GC_RIG -u GC_RIG_ROOT \
    -u BULLETFARM_RIG -u BULLETFARM_RIG_DIR -u BULLETFARM_FORGE -u BULLETFARM_FORGE_REPO -u BULLETFARM_FORGE_HOST -u BULLETFARM_WORKTREE_BASE \
    PATH="$S/bin:/usr/bin:/bin" CLAUDE_CONFIG_DIR="$S/claude-config" BULLETFARM_CITY_DIR="$S/city" "$@" "$BASH" "$PREFLIGHT"
}

preflight_args() {
  # preflight_args [VAR=value...] -- ARGS... — the same, with arguments.
  local vars=() n=0
  while [ $# -gt 0 ] && [ "$1" != -- ]; do vars[$n]="$1"; n=$((n + 1)); shift; done
  shift
  env -u GC_CITY -u GC_CITY_PATH -u GC_PACK_DIR -u GC_BIN -u GC_RIG -u GC_RIG_ROOT \
    -u BULLETFARM_RIG -u BULLETFARM_RIG_DIR -u BULLETFARM_FORGE -u BULLETFARM_FORGE_REPO -u BULLETFARM_FORGE_HOST -u BULLETFARM_WORKTREE_BASE \
    PATH="$S/bin:/usr/bin:/bin" CLAUDE_CONFIG_DIR="$S/claude-config" BULLETFARM_CITY_DIR="$S/city" ${vars[@]+"${vars[@]}"} \
    "$BASH" "$PREFLIGHT" "$@"
}

# Everything in order.
t_status "ready" 0 run_preflight
for check in gc-version bd-version city-pack tiers agent-tiers harness harness-auth rig effort store-city store-rig profile profile-branch gate-programs worktree-base claude-trust agent-rules forge-repo forge forge-push; do
  t_contains "check $check passes" "ok    $check" "$T_OUT"
done
t_contains "says ready" "preflight: ready" "$T_OUT"
t_eq "forge host from an scp-style remote" "auth status --hostname github.com" "$(cat "$S/gh.args")"
t_eq "worktree base created" "yes" "$([ -d "$S/city/worktrees/widget" ] && echo yes)"

t_contains "the rules are what Claude Code reports" "ok    agent-rules      Claude Code loads no instruction file, plugin or MCP server from outside the rig" "$T_OUT"
t_not_contains "a tier table like the pack's needs no word" "tier-defaults" "$T_OUT"
t_eq "the probe leaves nothing behind" "" "$(ls -A "$S/city/worktrees/widget")"

# The model and effort every role starts with: from the pack's files when gc
# cannot resolve the config, from gc's resolved config (city patches) when it can.
t_contains "role line: architect" "role  architect                claude strong   claude-opus-5-6    effort high" "$T_OUT"
t_contains "role line: integrator" "role  integrator               claude cheap    claude-sonnet-5-6  effort medium" "$T_OUT"
t_contains "the effort check summarizes the roles" "ok    effort           every role starts with an explicit model and effort, not the operator's settings: claude-opus-5-6 high x" "$T_OUT"
t_contains "and counts each model and effort" "claude-sonnet-5-6 medium x" "$T_OUT"
t_eq "one role line per role" "$(ls "$T_ROOT"/agents/*/agent.toml | wc -l | tr -d ' ')" "$(printf '%s\n' "$T_OUT" | grep -c '^role  ')"
cat > "$S/config.json" <<'EOF'
{"config":{"Workspace":{"Provider":"claude"},"Agents":[
  {"Name":"tester","Dir":"widget","Provider":"","OptionDefaults":{"model":"standard","effort":"low"}},
  {"Name":"integrator","Dir":"widget","Provider":"codex","OptionDefaults":{"model":"cheap"}}]}}
EOF
t_status "resolved config" 0 run_preflight FAKE_GC_CONFIG="$S/config.json"
t_contains "a city patch overrides a role's effort" "role  tester                   claude standard claude-opus-5-6    effort low (role override)" "$T_OUT"
t_contains "a role on another harness" "role  integrator               codex  cheap    gpt-5.6-luna       effort medium" "$T_OUT"
t_contains "the summary names an override" "claude-opus-5-6 low (tester) x1" "$T_OUT"
t_status "json roles" 0 preflight_args FAKE_GC_CONFIG="$S/config.json" -- --json
t_contains "json: a role" '{"role":"tester","harness":"claude","tier":"standard","model":"claude-opus-5-6","effort":"low","override":true}' "$T_OUT"
t_contains "json: a tier effort" '{"role":"architect","harness":"claude","tier":"strong","model":"claude-opus-5-6","effort":"high","override":false}' "$T_OUT"

# Agents do not load the operator's Claude Code settings: an effort there does
# not matter, a login or proxy there is missing for them and is named.
printf '{"effortLevel":"max","model":"opus","env":{"CLAUDE_CODE_EFFORT_LEVEL":"max"}}\n' > "$S/claude-config/settings.json"
t_status "the operator's effort does not matter" 0 run_preflight
t_contains "nothing of the operator's is used" "ok    agent-access     agents use nothing from the operator's own Claude Code settings" "$T_OUT"
printf '{"apiKeyHelper":"/x","env":{"HTTPS_PROXY":"secret-proxy"}}\n' > "$S/claude-config/settings.json"
t_status "a login and proxy in the operator's settings" 0 run_preflight
t_contains "are named with the place to put them" "$S/claude-config/settings.json, which sets apiKeyHelper, env.HTTPS_PROXY: if they cannot start or reach their model, put what they need in env under [providers.claude] in $S/city/providers.toml" "$T_OUT"
t_not_contains "without their values" secret-proxy "$T_OUT"
cp -f "$S/city/providers.toml" "$S/providers.bak"
sed 's/^env = { /&HTTPS_PROXY = "p", /' "$S/providers.bak" > "$S/city/providers.toml"
t_status "a proxy the city sets too" 0 run_preflight
t_contains "is not named" "which sets apiKeyHelper: if" "$T_OUT"
grep -v '^args_append = ' "$S/providers.bak" > "$S/city/providers.toml"
t_status "a city whose agents load the operator's setup" 1 run_preflight
t_contains "is not ready" "FAIL  tiers" "$T_OUT"
t_contains "and the reason is given" "can use the operator's MCP servers and account connectors" "$T_OUT"
cp -f "$S/providers.bak" "$S/city/providers.toml"
cp -f "$S/city/city.toml" "$S/city.bak"
sed 's/^provider = "claude"/provider = "codex"/' "$S/city.bak" > "$S/city/city.toml"
t_status "a Codex-only city ignores Claude Code's settings" 0 run_preflight
t_contains "Codex roles" "role  architect                codex  strong   gpt-5.6-sol        effort high" "$T_OUT"
cp -f "$S/city.bak" "$S/city/city.toml"
rm -f "$S/claude-config/settings.json"

# Instruction files above the worktrees, such as the operator's
# ~/.claude/CLAUDE.md, count as project files for Claude Code (bf-1rk.3.43).
# The city's settings leave them out.
mkdir -p "$S/.claude/rules" && echo 'Personal.' > "$S/.claude/CLAUDE.md"
t_status "an operator's file above the city" 0 run_preflight
t_contains "does not reach agents" "ok    agent-rules" "$T_OUT"
mv -f "$S/city/.claude/settings.json" "$S/agent-settings.bak"
t_status "a city without those settings" 1 run_preflight
t_contains "is not ready, and names the file and the command" "FAIL  agent-rules      agents load what is not the rig's: $S/.claude/CLAUDE.md; run bulletfarm --city '$S/city' upgrade-city" "$T_OUT"
rm -f "$S/.claude/CLAUDE.md"
t_status "with nothing there to load" 0 run_preflight
echo 'Personal rule.' > "$S/.claude/rules/style.md"
t_status "a personal rule" 1 run_preflight
t_contains "is named as well" "$S/.claude/rules/style.md" "$T_OUT"
rm -rf "$S/.claude"
echo '{' > "$S/city/.claude/settings.json"
t_status "settings that cannot be read" 1 run_preflight
t_contains "are named" "FAIL  agent-rules      $S/city/.claude/settings.json is not valid JSON" "$T_OUT"
mv -f "$S/agent-settings.bak" "$S/city/.claude/settings.json"
# Claude Code has the last word: what it loads against the settings fails too.
t_status "a file Claude Code loads all the same" 1 run_preflight FAKE_CLAUDE_LOADS=/elsewhere/CLAUDE.md
t_contains "is found by asking it" "what is not the rig's: /elsewhere/CLAUDE.md" "$T_OUT"
t_status "an organisation's managed file" 0 run_preflight FAKE_CLAUDE_LOADS=/elsewhere/CLAUDE.md FAKE_CLAUDE_LOADS_TYPE=Managed
t_status "a plugin of the operator's" 1 run_preflight FAKE_CLAUDE_PLUGINS=notes@market FAKE_CLAUDE_MCP=mail
t_contains "is named, as is an MCP server" "FAIL  agent-rules      agents load what is not the rig's: plugin notes@market, MCP server mail; set args_append under [providers.claude]" "$T_OUT"
t_eq "asking never reaches a model" no "$([ -e "$S/model-calls" ] && echo yes || echo no)"

# Claude Code's folder trust (bf-1rk.3.35): preflight names the step and leaves
# the consent to the operator.
trust="$S/claude-config/.claude.json"
cp -f "$trust" "$S/trust.bak"
for state in '{"projects":{}}' "{\"projects\":{\"$S/rig\":{\"hasTrustDialogAccepted\":false}}}" "{\"projects\":{\"$S\":{\"hasTrustDialogAccepted\":true}}}"; do
  printf '%s\n' "$state" > "$trust"
  t_status "no trust in the rig: $state" 1 run_preflight
  t_contains "names the one step" "FAIL  claude-trust     Claude Code has not been told to trust $S/rig, so agents exit at its question 'Trust this folder?'; if you trust this repository, run cd '$S/rig' && claude, choose 'Yes, I trust this folder' and leave with /exit" "$T_OUT"
  t_eq "and records nothing" "$state" "$(cat "$trust")"
done
rm -f "$trust"
t_status "Claude Code never started here" 1 run_preflight
t_contains "is no trust either" "FAIL  claude-trust" "$T_OUT"
cp -f "$S/trust.bak" "$trust"
. "$T_ROOT/lib/agent-isolation.sh"
git -C "$S/rig" worktree add -q "$S/linked" -b linked
t_eq "a linked worktree is trusted through its main checkout" "$S/rig" "$(bf_claude_trust_dir "$S/linked")"
git -C "$S/rig" worktree remove --force "$S/linked"
git -C "$S/rig" branch -q -D linked

# A city keeps the tiers it was made with (bf-1rk.3.60): a difference is said,
# never failed, and the operator's own choice is told from an earlier default.
cp -f "$S/city/providers.toml" "$S/providers.bak"
sed -e '/value = "strong"/s/claude-opus-5-6/claude-fable-5-2/' -e '/value = "cheap"/s/claude-sonnet-5-6/claude-opus-5-6/' "$S/providers.bak" > "$S/city/providers.toml"
t_status "an older city's tiers" 0 run_preflight
t_contains "an earlier default is named" "ok    tier-defaults    the city's tiers differ from the pack's defaults: claude strong is claude-fable-5-2 high, an earlier default, now claude-opus-5-6 high" "$T_OUT"
t_contains "and the operator's own choice" "claude cheap is claude-opus-5-6 medium, your own choice, the default is claude-sonnet-5-6 medium" "$T_OUT"
t_contains "with the command that moves the first" "upgrade-city --apply-tiers moves the earlier defaults and leaves your own choices" "$T_OUT"
cp -f "$S/providers.bak" "$S/city/providers.toml"

# A tier without an effort fails both the table and the role check.
cp -f "$S/city/providers.toml" "$S/providers.bak"
sed '/value = "standard"/s/"claude-opus-5-6", "--effort", "high"/"claude-opus-5-6"/' "$S/providers.bak" > "$S/city/providers.toml"
t_status "a tier without an effort" 1 run_preflight
t_contains "the table names the tier" "tier 'standard' must set exactly one effort" "$T_OUT"
t_contains "the role check names the roles" "FAIL  effort           no model or no effort (low medium high xhigh max) for: backend," "$T_OUT"
cp -f "$S/providers.bak" "$S/city/providers.toml"

# Each failure is reported, and the exit code is 1.
t_status "Claude authentication unavailable" 1 run_preflight FAKE_CLAUDE_AUTH_RC=1
t_contains "harness auth failure" "FAIL  harness-auth" "$T_OUT"
t_contains "harness login instruction" "FAIL  harness-auth     Claude Code could not confirm authentication; run claude auth status, or log in with claude auth login" "$T_OUT"
t_not_contains "harness output stays private" "private harness output" "$T_OUT"

t_status "old gc" 1 run_preflight FAKE_GC_VERSION=1.4.2
t_contains "names the floor, then the fix" "FAIL  gc-version       1.4.2 is older than 1.5.1; upgrade gc to 1.5.1 or newer" "$T_OUT"
t_contains "says not ready" "preflight: not ready" "$T_OUT"

t_status "old bd" 1 run_preflight FAKE_BD_VERSION=1.3.0
t_contains "bd floor" "FAIL  bd-version" "$T_OUT"

t_status "store unreachable" 1 run_preflight FAKE_STORE_DOWN=1
t_contains "city store" "FAIL  store-city" "$T_OUT"
t_contains "rig store" "FAIL  store-rig" "$T_OUT"

sed 's/^dolt.auto-commit: on/dolt.auto-commit: off/' "$S/rig/.beads/config.yaml" > "$S/cfg" && mv -f "$S/cfg" "$S/rig/.beads/config.yaml"
t_status "rig store unpinned" 1 run_preflight
t_contains "names the pin" "FAIL  store-rig        dolt.auto-commit is not pinned" "$T_OUT"
t_contains "city store still fine" "ok    store-city" "$T_OUT"
printf 'issue-prefix: widget\ndolt.auto-commit: on\n' > "$S/rig/.beads/config.yaml"

t_status "rig store with a Dolt remote" 1 run_preflight FAKE_REMOTES='[{"name":"origin","url":"git+https://example.org/widget.git"}]'
t_contains "names the remote" "FAIL  rig-store-remote the rig's bead store has a Dolt remote: origin git+https://example.org/widget.git" "$T_OUT"
t_contains "says how to remove it" "call dolt_remote('remove','origin')" "$T_OUT"
t_status "rig store without one" 0 run_preflight
t_contains "says so" "ok    rig-store-remote" "$T_OUT"

cp -f "$S/city/.gc/site.toml" "$S/site.bak"
sed 's/^workspace_name.*/workspace_name = "widget"/' "$S/site.bak" > "$S/city/.gc/site.toml"
t_status "rig named like its city" 1 run_preflight
t_contains "names the clash" "FAIL  rig              the city is named 'widget' too" "$T_OUT"
t_contains "says how to rename the city" "set workspace_name in $S/city/.gc/site.toml" "$T_OUT"
cp -f "$S/site.bak" "$S/city/.gc/site.toml"

t_status "forge not logged in" 1 run_preflight GC_TEST_AUTH_RC=1
t_contains "says how to log in" "gh auth login --hostname github.com" "$T_OUT"

t_status "forge override" 0 run_preflight BULLETFARM_FORGE=gitlab
t_contains "glab used" "glab logged in to github.com" "$T_OUT"

git -C "$S/rig" remote set-url origin https://forge.example.org/team/widget.git
t_status "unknown forge host" 1 run_preflight
t_contains "asks for BULLETFARM_FORGE" "cannot tell the forge of 'forge.example.org'" "$T_OUT"
git -C "$S/rig" remote set-url origin https://gitlab.example.org/team/widget.git
t_status "gitlab host detected" 0 run_preflight
t_eq "glab asked about the host" "auth status --hostname gitlab.example.org" "$(cat "$S/glab.args")"
git -C "$S/rig" remote remove origin
t_status "no origin" 1 run_preflight
t_contains "no origin message" "rig has no origin remote" "$T_OUT"

# A rig whose origin is a local path shows no forge and no repository: both
# must come from the rig's settings before a run can publish.
git -C "$S/rig" remote add origin "$S/bare.git"
t_status "local origin without settings" 1 run_preflight
t_contains "the local origin accepts the dry-run push" "ok    forge-push" "$T_OUT"
t_contains "names the forge setting" "set rig.widget.forge in $S/city/.gc/bulletfarm.conf (or BULLETFARM_FORGE) to github or gitlab" "$T_OUT"
conf="$S/city/.gc/bulletfarm.conf"
git config --file "$conf" rig.widget.forge github
t_status "local origin without a repository" 1 run_preflight
t_contains "repository check fails" "FAIL  forge-repo" "$T_OUT"
t_contains "names the repository setting" "set rig.widget.repository to owner/name (GitHub) or group[/subgroup]/project (GitLab) in $conf" "$T_OUT"
t_contains "login is still checked" "ok    forge            gh logged in" "$T_OUT"
git config --file "$conf" rig.widget.repository example/widget
t_status "repository from the rig's settings" 0 run_preflight
t_contains "repository reported" "ok    forge-repo       github repository example/widget" "$T_OUT"
git config --file "$conf" rig.widget.repository 'example/group/widget'
t_status "malformed GitHub repository" 1 run_preflight
t_contains "names the bad value" "rig.widget.repository must be owner/name" "$T_OUT"
rm -f "$conf"
git -C "$S/rig" remote set-url origin git@github.com:example/widget.git

t_status "worktree base not writable" 1 run_preflight BULLETFARM_WORKTREE_BASE=/dev/null/wt
t_contains "worktree failure" "FAIL  worktree-base" "$T_OUT"

t_status "rig unbound" 1 run_preflight BULLETFARM_RIG=other
t_contains "rig failure" "FAIL  rig" "$T_OUT"
t_not_contains "no store-rig check without a rig" "store-rig" "$T_OUT"

cp -f "$S/city/providers.toml" "$S/providers.bak"
sed 's/value = "strong"/value = "opus"/' "$S/providers.bak" > "$S/city/providers.toml"
t_status "bad tier table" 1 run_preflight
t_contains "tier failure" "FAIL  tiers" "$T_OUT"
cp -f "$S/providers.bak" "$S/city/providers.toml"

cp -f "$S/city/city.toml" "$S/city.bak"
sed 's/^provider = "claude"/provider = "codex"/' "$S/city.bak" > "$S/city/city.toml"
t_status "Codex city checks CLI presence" 0 run_preflight FAKE_CLAUDE_AUTH_RC=1
t_not_contains "Claude auth check only runs for Claude" "harness-auth" "$T_OUT"
t_not_contains "and so does the trust check" "claude-trust" "$T_OUT"
sed 's/^provider = "claude"/provider = "gemini"/' "$S/city.bak" > "$S/city/city.toml"
t_status "unsupported harness" 1 run_preflight
t_contains "harness failure" "FAIL  harness" "$T_OUT"
rm -f "$S/bin/claude"
cp -f "$S/city.bak" "$S/city/city.toml"
t_status "harness CLI missing" 1 run_preflight
t_contains "harness not on PATH" "default harness 'claude' is not on PATH" "$T_OUT"
printf '#!/bin/sh\nexit 0\n' > "$S/bin/claude"; chmod +x "$S/bin/claude"

# gc forwards its global flags as the first arguments:
# `gc --city C --rig R bulletfarm preflight` runs `run.sh --city C --rig R`.
t_status "gc-forwarded --city and --rig" 0 preflight_args BULLETFARM_CITY_DIR="$S/nowhere" -- \
  --city "$S/city" --rig widget
t_contains "flag beats env" "city  $S/city" "$T_OUT"
t_contains "rig by name" "ok    rig              widget -> $S/rig" "$T_OUT"
t_status "--rig by path" 0 preflight_args -- --rig "$S/rig"
t_contains "rig found by its directory" "ok    rig              widget -> $S/rig" "$T_OUT"

# --json: one object on stdout, same exit codes.
json_preflight() { preflight_args "$@" -- --json 2>/dev/null; }
t_status "json ready" 0 json_preflight
t_contains "json: ready" "{\"city\":\"$S/city\",\"ready\":true,\"checks\":[{\"name\":\"gc-version\",\"ok\":true,\"detail\":\"1.5.1 (>= 1.5.1)\",\"fix\":\"\"}," "$T_OUT"
t_not_contains "json: no text lines" "preflight: ready" "$T_OUT"
t_eq "json: one line" "1" "$(printf '%s\n' "$T_OUT" | wc -l | tr -d ' ')"
t_status "json not ready" 1 json_preflight FAKE_BD_VERSION=1.3.0
t_contains "json: failed check, its fix apart" '{"name":"bd-version","ok":false,"detail":"1.3.0 is older than 1.3.4","fix":"upgrade bd to 1.3.4 or newer"}' "$T_OUT"
t_contains "json: not ready" '"ready":false' "$T_OUT"
if command -v python3 >/dev/null 2>&1; then
  t_status "json parses" 0 python3 -c 'import json,sys; json.loads(sys.argv[1])' "$T_OUT"
fi

# Each failed check says what is wrong in "detail" and how to fix it in
# "fix"; a passed check has an empty "fix". json_fixes LABEL [VAR=value...]
# runs preflight --json, which must fail, and checks every check's fix.
json_fixes() {
  local label="$1"; shift
  t_status "json: $label fails" 1 json_preflight "$@"
  [ -x "$S/bin/jq" ] || return 0
  t_eq "json: $label: every failed check has a fix, every passed one none" "" \
    "$(printf '%s' "$T_OUT" | "$S/bin/jq" -r '.checks[] | select(if .ok then .fix != "" else (.fix == "" or .detail == "") end) | .name')"
}
json_fixes "old tools, stores down, no forge login, no worktree base" FAKE_BD_VERSION=1.3.0 FAKE_GC_VERSION=1.4.2 FAKE_STORE_DOWN=1 \
  GC_TEST_AUTH_RC=1 BULLETFARM_WORKTREE_BASE=/dev/null/wt
t_contains "json: the login fix is apart from the message" "cannot read a login kept only in the keychain\",\"fix\":\"run gh auth login --hostname github.com" "$T_OUT"
t_contains "json: the store fix" '"name":"store-city","ok":false,"detail":"pinned but a read failed","fix":"start the city (gc start' "$T_OUT"
json_fixes "unbound rig" BULLETFARM_RIG=other
json_fixes "unknown forge" BULLETFARM_FORGE=bitbucket
t_contains "json: the forge setting is the fix" "\"fix\":\"set rig.widget.forge in $S/city/.gc/bulletfarm.conf (or BULLETFARM_FORGE) to github or gitlab\"" "$T_OUT"

# Dispatch needs the confirmed profile, so preflight checks it; setup's own
# preflight runs before the profile is drafted and leaves it out.
mv -f "$S/city/.gc/bulletfarm/profiles/widget/confirmed.sha256" "$S/confirmed.sha256"
t_status "profile unconfirmed" 1 run_preflight
t_contains "names the profile" "FAIL  profile          rig profile is unconfirmed; review it with bulletfarm profile show, verify and approve" "$T_OUT"
json_fixes "unconfirmed profile"
t_contains "json: the profile's fix" '{"name":"profile","ok":false,"detail":"rig profile is unconfirmed","fix":"review it with bulletfarm profile show, verify and approve"}' "$T_OUT"
t_status "setup leaves the profile out" 0 preflight_args -- --setup
t_not_contains "no profile row during setup" "profile" "$T_OUT"
mv -f "$S/confirmed.sha256" "$S/city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
cp -f "$S/rig/.bulletfarm/profile.toml" "$S/profile.bak"
printf '[commands]\ntest="true"\n' >> "$S/rig/.bulletfarm/profile.toml"
t_status "profile edited after confirmation" 1 run_preflight
t_contains "says it changed" "FAIL  profile          rig profile changed after confirmation" "$T_OUT"
rm -f "$S/rig/.bulletfarm/profile.toml"
t_status "profile missing from the checkout" 1 run_preflight
t_contains "says it is missing" "confirmed rig profile is missing from the rig checkout" "$T_OUT"

# Final checks: one line each, their prerequisites run from the rig checkout
# as a gate runs them. A required one that cannot run fails preflight; an
# advisory one passes and says the final gate will skip it.
cp -f "$S/profile.bak" "$S/rig/.bulletfarm/profile.toml"
cat >> "$S/rig/.bulletfarm/profile.toml" <<EOF
[final_checks.integration]
command = "./scripts/integration"
requires = ['printf "%s %s" "\$HOME" "\$PWD" > "$S/prerequisite.env"', 'test -e "$S/runtime-ready"']
verifies = "Database migrations"
[final_checks.contract]
command = "./scripts/contract"
requires = ['test -e "$S/contract-ready"']
advisory = true
EOF
confirm_profile || exit 1
t_status "a required final check this host cannot run" 1 run_preflight
t_contains "names the check and its prerequisite" "FAIL  final_checks.integration unavailable to gates: prerequisite \`test -e \"$S/runtime-ready\"\` failed (exit 1); the final gate stops before publishing" "$T_OUT"
t_contains "names the setting to fix" "or set final_checks.integration.advisory = true in .bulletfarm/profile.toml and approve it" "$T_OUT"
t_contains "an advisory one passes" "ok    final_checks.contract unavailable to gates (prerequisite \`test -e \"$S/contract-ready\"\` failed (exit 1)); it is advisory, so the final gate records it as skipped and leaves it to Manual QA" "$T_OUT"
t_eq "prerequisites run as a gate runs, from the rig" "$S/city $S/rig" "$(cat "$S/prerequisite.env")"
json_fixes "final check unavailable"
t_contains "json: the final check's fix" '"name":"final_checks.integration","ok":false' "$T_OUT"
touch "$S/runtime-ready"
t_status "prerequisites hold" 0 run_preflight
t_contains "the final gate will run it" "ok    final_checks.integration its prerequisites hold as gates run them; the final gate runs ./scripts/integration" "$T_OUT"
t_status "setup leaves final checks out" 0 preflight_args -- --setup
t_not_contains "no final check rows during setup" "final_checks" "$T_OUT"
cp -f "$S/profile.bak" "$S/rig/.bulletfarm/profile.toml"
confirm_profile || exit 1

# Every program a check needs must be where gates look: the ones its command
# starts, and the ones the scout found behind it.
mkdir -p "$S/tools" "$S/city/.gc/bulletfarm/profiles/widget/profile-1"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\nbuild="true"\nlint="true --all"\ntest="echo start && widget-gen --check"\n' > "$S/rig/.bulletfarm/profile.toml"
confirm_profile || exit 1
t_status "a program no one has" 1 run_preflight
t_contains "is named with its command" "FAIL  gate-programs    gates do not find widget-gen (test) on their PATH; install it, then run bulletfarm profile verify from a shell that finds it" "$T_OUT"
printf '#!/bin/sh\n' > "$S/tools/widget-gen"; chmod +x "$S/tools/widget-gen"
t_status "one only this shell finds" 1 run_preflight PATH="$S/bin:$S/tools:/usr/bin:/bin"
t_contains "is named with its place" "this shell finds $S/tools/widget-gen: run bulletfarm profile verify here" "$T_OUT"
json_fixes "a program gates do not find"
printf '%s\n' "$S/bin:$S/tools:/usr/bin:/bin" > "$S/city/.gc/bulletfarm/gate-path"
t_status "one gates find" 0 run_preflight
t_contains "passes" "ok    gate-programs    gates find the programs the project's checks start" "$T_OUT"
t_contains "no command names a path of this machine" "ok    profile-paths    the project's commands name no path of this machine" "$T_OUT"
# One that does is published with the committed profile: a warning.
sed "s|widget-gen --check|$S/rig/tools/gen --check|" "$S/rig/.bulletfarm/profile.toml" > "$S/local" && cp -f "$S/rig/.bulletfarm/profile.toml" "$S/plain" && cp -f "$S/local" "$S/rig/.bulletfarm/profile.toml"
confirm_profile || exit 1
t_status "a path of this machine does not fail preflight" 0 run_preflight
t_contains "it is named with its command" "ok    profile-paths    test names $S/rig/tools/gen, a path of this machine. The profile is committed" "$T_OUT"
cp -f "$S/plain" "$S/rig/.bulletfarm/profile.toml"
confirm_profile || exit 1
area="$S/city/.gc/bulletfarm/profiles/widget"
echo '{"bead_id":"wd-1","run_id":"profile-1","hidden":true}' > "$area/scout.json"
cp -f "$S/rig/.bulletfarm/profile.toml" "$area/profile-1/profile.toml"
echo '{"evidence":{"build":{"programs":["true"]},"lint":{"programs":["gadget-gen"]},"test":{"programs":["widget-gen"]}}}' > "$area/profile-1/receipt.json"
t_status "a program the scout found behind a command" 1 run_preflight
t_contains "is needed too" "gates do not find gadget-gen (lint) on their PATH" "$T_OUT"
sed 's/true --all/true --some/' "$area/profile-1/profile.toml" > "$S/scouted" && cp -f "$S/scouted" "$area/profile-1/profile.toml"
t_status "for a command edited since it is only a note" 0 run_preflight
t_contains "which names it" "they do not find gadget-gen (lint), which the scout listed for an earlier version of that command" "$T_OUT"
rm -rf "$area/scout.json" "$area/profile-1"
cp -f "$S/profile.bak" "$S/rig/.bulletfarm/profile.toml"
confirm_profile || exit 1

# Dispatch reads the profile committed on the target branch, so one that is
# confirmed but not there is not ready (bf-1rk.3.19).
printf 'schema=1\nlanguages=["other"]\n[surfaces]\nsource=["**"]\n[commands]\n' > "$S/other.toml"
push_profile "$S/other.toml"
t_status "the target branch carries another profile" 1 run_preflight
t_contains "the installed one is still confirmed" "ok    profile " "$T_OUT"
t_contains "says dispatch would refuse" "FAIL  profile-branch   dispatch to main would be refused: the target branch carries a different rig profile than the one confirmed; commit .bulletfarm/profile.toml as confirmed to main and push it" "$T_OUT"
json_fixes "profile not on the target branch"
git -C "$S/target" rm -q .bulletfarm/profile.toml && push_profile /dev/null && git -C "$S/target" rm -q .bulletfarm/profile.toml &&
  git -C "$S/target" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm Remove && git -C "$S/target" push -q origin HEAD:refs/heads/main
t_status "the target branch carries none" 1 run_preflight
t_contains "says it is not committed" "the confirmed rig profile is not committed on the target branch" "$T_OUT"
json_fixes "a target branch origin does not have" FAKE_BRANCH=missing
t_contains "names the branch" "cannot fetch the target branch missing from origin" "$T_OUT"
json_fixes "a rig without a default branch" FAKE_BRANCH=
confirm_profile || exit 1

# The pack the city names (bf-1rk.4.4) and what an idle city costs (bf-1rk.3.23).
cp -f "$S/city/pack.toml" "$S/pack.bak"
sed "s|^source = .*|source = \"$S/Cellar/bulletfarm/0.0.9/libexec/bulletfarm/build.old\"|" "$S/pack.bak" > "$S/city/pack.toml"
t_status "the pack's version was removed" 1 run_preflight
t_contains "names the path and the fix" "FAIL  city-pack        $S/city/pack.toml names the Bullet Farm pack at $S/Cellar/bulletfarm/0.0.9/libexec/bulletfarm/build.old, which is not there" "$T_OUT"
t_contains "the exact command" "run bulletfarm --city '$S/city' upgrade-city" "$T_OUT"
t_not_contains "checks that need gc to load the city are not guessed at" "store-city" "$T_OUT"
json_fixes "missing pack"
cp -f "$S/pack.bak" "$S/city/pack.toml"
t_status "gc's model-run maintenance order" 0 run_preflight FAKE_ORDER=mol-dog-stale-db
t_contains "its cost is named" "ok    idle-cost        gc's order mol-dog-stale-db starts a model session every four hours" "$T_OUT"
t_status "without it" 0 run_preflight
t_not_contains "nothing is said" "idle-cost" "$T_OUT"
t_contains "a city under a temporary directory is named" "ok    city-location    $S/city is under a temporary directory" "$T_OUT"

# forge-push: the publication gate's push, as a dry run that writes nothing,
# and the forge login, both in the environment gc gives a gate.
t_eq "the dry runs wrote nothing" "" "$(git --git-dir "$S/remote.git" for-each-ref; git --git-dir "$S/bare.git" for-each-ref)"
t_status "gates' forge login" 0 run_preflight GH_CONFIG_DIR="$S/shell-gh" GH_TOKEN=shell-token
t_contains "the login is checked as gates see it" "ok    forge            gh logged in to github.com as gates see it (HOME=$S/city, gh configuration " "$T_OUT"
t_contains "gh ran with HOME set to the city and without the shell's token" "home=$S/city config=" "$(cat "$S/gh.env")"
t_contains "and without the shell's configuration directory" " token=none" "$(cat "$S/gh.env")"
t_not_contains "the shell's configuration directory stays out" "shell-gh" "$(cat "$S/gh.env")"
conf="$S/city/.gc/bulletfarm.conf"
git config --file "$conf" rig.widget.forgeConfigDir "$S/operator-gh"
t_status "the recorded CLI configuration" 0 run_preflight
t_eq "gh reads the recorded configuration" "home=$S/city config=$S/operator-gh token=none" "$(cat "$S/gh.env")"
t_status "gh not logged in as gates see it" 1 run_preflight GC_TEST_AUTH_RC=1
t_contains "names the reason and the fixes" "gh is not logged in to github.com as gates see it: gc runs gates with HOME set to the city, so gh reads its login from $S/operator-gh (rig.widget.forgeConfigDir in $conf) and cannot read a login kept only in the keychain; run gh auth login --hostname github.com --insecure-storage, or put GH_TOKEN=<token> in $S/city/.gc/bulletfarm/forge.env (chmod 600)" "$T_OUT"

git -C "$S/rig" remote set-url origin https://github.com/example/widget.git
printf '%s\n' "remote: Invalid username or token. Password authentication is not supported for Git operations." \
  "fatal: Authentication failed for 'https://github.com/example/widget.git/'" > "$S/push.error"
t_status "push authentication refused" 1 run_preflight GH_TOKEN=shell-token GIT_ASKPASS=/usr/bin/false
t_contains "names the push check" "FAIL  forge-push       origin refused to authenticate a push as gates push (remote: Invalid username or token." "$T_OUT"
t_contains "says why the shell differs" "gates run with HOME set to the city, so they read no global git configuration and no keychain login" "$T_OUT"
t_contains "names the rig-local helper" "git -C '$S/rig' config credential.https://github.com.helper '' && git -C '$S/rig' config --add credential.https://github.com.helper '!gh auth git-credential'" "$T_OUT"
t_contains "names a login gates can read" "gh auth login --insecure-storage --hostname github.com" "$T_OUT"
t_contains "names the forge env file" "GH_TOKEN=<token> in $S/city/.gc/bulletfarm/forge.env (chmod 600)" "$T_OUT"
t_eq "the probe ran as a gate runs" "home=$S/city config=$S/operator-gh token=none prompt=0 askpass=none" "$(cat "$S/push.env")"
json_fixes "push refused" GH_TOKEN=shell-token GIT_ASKPASS=/usr/bin/false
t_contains "json: the credential advice is the push's fix" '"detail":"origin refused to authenticate a push as gates push (remote: Invalid username or token. Password authentication is not supported for Git operations.)","fix":"gates run with HOME set to the city' "$T_OUT"

# A token in the city's forge env file reaches the push and the forge CLI.
env_file="$S/city/.gc/bulletfarm/forge.env"
printf '# for gates\nGH_TOKEN=file-token\n' > "$env_file"
chmod 644 "$env_file"
t_status "a forge env file others can read" 1 run_preflight
t_contains "is refused with the fix" "FAIL  forge-env        the forge env file $env_file is readable by other users; run: chmod 600 '$env_file'" "$T_OUT"
t_contains "and the gate checks cannot use it" "FAIL  forge-push       the forge env file" "$T_OUT"
json_fixes "unsafe forge env file"
chmod 600 "$env_file"
t_status "the forge env file in use" 1 run_preflight
t_contains "is reported" "ok    forge-env        gates read forge tokens from $env_file" "$T_OUT"
t_eq "gh got the file's token" "home=$S/city config=$S/operator-gh token=file-token" "$(cat "$S/gh.env")"
t_eq "and so did the push" "home=$S/city config=$S/operator-gh token=file-token prompt=0 askpass=none" "$(cat "$S/push.env")"
t_not_contains "the token never reaches the output" "file-token" "$T_OUT"
rm -f "$env_file"
git config --file "$conf" --unset rig.widget.forgeConfigDir

echo "fatal: unable to access 'https://github.com/example/widget.git/': Could not resolve host: github.com" > "$S/push.error"
t_status "push unreachable" 1 run_preflight
t_contains "other push failures are reported as they are" "FAIL  forge-push       a dry-run push to origin failed: fatal: unable to access" "$T_OUT"
t_not_contains "without credential advice" "credential.https" "$T_OUT"
git -C "$S/rig" remote set-url origin "$S/missing.git"
t_status "a local origin that refuses the push" 1 run_preflight BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example/widget
t_contains "names the refusal" "FAIL  forge-push       a dry-run push to origin failed: fatal: '$S/missing.git' does not appear to be a git repository" "$T_OUT"
git -C "$S/rig" remote set-url origin git@github.com:example/widget.git
t_status "the push works again" 0 run_preflight

# Cannot run at all: exit 2.
t_status "no city" 2 run_preflight BULLETFARM_CITY_DIR="$S/nowhere"
t_status "unknown argument" 2 "$BASH" "$PREFLIGHT" --bogus
t_status "help" 0 "$BASH" "$PREFLIGHT" --help
t_contains "help documents exit codes" "2  preflight could not run" "$T_OUT"

t_status "ready again" 0 run_preflight

t_done
