# What gc really starts a Claude Code agent with: none of the operator's own
# settings, memory, MCP servers or connectors, and a browser for Manual QA only.
# The harness is a recorder, so no model session starts and no token is spent.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped live gc fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"
registered=0
cleanup() {
  gc stop "$city" >/dev/null 2>&1 || true
  [ "$registered" = 0 ] || gc unregister "$city" >/dev/null 2>&1 || true
  t_cleanup
}
trap cleanup EXIT
git init -q -b main "$rig" && git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m Seed || exit 1
mkdir -p "$s/seen"
cat > "$s/claude" <<STUB
#!/usr/bin/env ruby
require 'json'
seen = {argv: ARGV, memory: ENV['CLAUDE_CODE_DISABLE_AUTO_MEMORY'], agent: ENV['GC_TEMPLATE'] || ENV['GC_AGENT']}
File.write("$s/seen/#{Process.pid}.tmp", JSON.generate(seen))
File.rename("$s/seen/#{Process.pid}.tmp", "$s/seen/#{Process.pid}.json")
sleep 120
STUB
chmod +x "$s/claude"
"$T_ROOT/city/create.sh" --city "$city" --city-name agent-launch --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
sed "s|^base = \"builtin:claude\"\$|&\\
command = \"$s/claude\"|" "$T_ROOT/city/providers.toml" > "$city/providers.toml"
gc start "$city" > "$s/start.log" 2>&1 || { cat "$s/start.log"; exit 1; }
registered=1
for role in tester manual-qa; do
  gc --city "$city" --rig fixture session new "fixture/bulletfarm.$role" --no-attach > "$s/$role.log" 2>&1 || cat "$s/$role.log"
done
seen() { cat "$s"/seen/*.json 2>/dev/null | jq -s --arg role "$1" 'map(select((.agent // "") | test("bulletfarm[.]" + $role)))[0] // empty'; }
for ((n=0;n<60;n++)); do { [ -n "$(seen tester)" ] && [ -n "$(seen manual-qa)" ]; } && break; sleep 1; done
for role in tester manual-qa; do
  launch="$(seen "$role")"
  t_eq "$role started" yes "$([ -n "$launch" ] && echo yes || echo no)"
  t_eq "$role loads project settings only" project "$(jq -r '.argv as $a | $a[($a | index("--setting-sources")) + 1]' <<< "$launch")"
  t_eq "$role has no MCP servers but its own" true "$(jq '.argv | any(. == "--strict-mcp-config")' <<< "$launch")"
  t_eq "$role keeps no memory between runs" 1 "$(jq -r .memory <<< "$launch")"
  t_eq "$role gets no instruction files from above its worktree" true \
    "$(jq -r '.argv as $a | $a[($a | index("--settings")) + 1]' <<< "$launch" | xargs cat | jq --arg file "$city/worktrees/CLAUDE.md" '.claudeMdExcludes | index($file) != null')"
  t_eq "$role keeps gc's hooks" true "$(jq '.argv | any(. == "--settings")' <<< "$launch")"
done
t_eq 'the Tester has no browser' false "$(jq '.argv | any(. == "--mcp-config")' <<< "$(seen tester)")"
t_eq 'Manual QA gets Playwright MCP, as written' '["playwright"] npx ${TMPDIR:-/tmp}/bulletfarm-browser' \
  "$(jq -r '.argv as $a | $a[($a | index("--mcp-config")) + 1] | fromjson | "\(.mcpServers | keys | tojson) \(.mcpServers.playwright.command) \(.mcpServers.playwright.args[-1])"' <<< "$(seen manual-qa)")"
[ "$T_FAILS" -eq 0 ] || { cat "$s"/seen/*.json "$s"/*.log 2>/dev/null | cut -c1-1500; gc --city "$city" session list --state all 2>&1 | tail -5; }
t_done
