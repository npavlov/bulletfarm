# Contract: risk-based triage routes security to an independent fixed-tier pool.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
work="$city/.gc/bulletfarm/reviews/demo/review-1"
mkdir -p "$work/inputs" "$T_SCRATCH/bin"
echo '{"scope":"full","reason":"the branch was rebased and its diff changed"}' > "$work/inputs/scope.json"
head='0123456789abcdef0123456789abcdef01234567'
cat > "$work/triage.json" <<JSON
{"receipt":"bulletfarm/review-triage/v2","review_id":"review-1","head_sha":"$head","status":"done","risk":"high","tier":"strong","lanes":[{"lane":"security","reason":"The authorization guard on an untrusted request changed."}],"contracts":[]}
JSON
export BF_GATE_STORE="$T_SCRATCH/store" BF_GATE_COOK="$T_SCRATCH/cook" GC_BIN="$T_SCRATCH/bin/gc"
ruby -rjson - "$BF_GATE_STORE" "$city" "$work" "$head" <<'RUBY' || exit 1
store, city, work, head = ARGV
records = {
  'review-1' => {'id'=>'review-1', 'metadata'=>{'bf.head_sha'=>head}},
  'triage-step' => {'id'=>'triage-step', 'metadata'=>{
    'bf.review_id'=>'review-1', 'bf.rig'=>'demo', 'bf.workspace'=>work,
    'bf.review_phase'=>'triage', 'bf.run_id'=>'run-1', 'gc.root_bead_id'=>'root-1'}},
  'final-iteration' => {'id'=>'final-iteration', 'metadata'=>{
    'gc.root_bead_id'=>'root-1', 'bf.review_phase'=>'final',
    'gc.step_ref'=>'bulletfarm-review.final.iteration.1'}}
}
File.write(store, JSON.generate(records))
RUBY
cat > "$GC_BIN" <<'FAKE'
#!/usr/bin/env ruby
require 'json'
records = JSON.parse(File.read(ENV.fetch('BF_GATE_STORE')))
if ARGV.include?('show')
  id = ARGV[ARGV.index('show') + 1]
  puts JSON.generate([records.fetch(id)])
elsif ARGV.include?('list')
  if ARGV.include?('bf.review_phase=final')
    puts JSON.generate([records.fetch('final-iteration')])
  else
    puts '[]'
  end
elsif ARGV.include?('cook')
  File.write(ENV.fetch('BF_GATE_COOK'), JSON.generate(ARGV))
  puts JSON.generate({'ok'=>true, 'root_id'=>'lanes-root'})
elsif ARGV.include?('update')
  id = ARGV[ARGV.index('update') + 1]
  ARGV.drop(ARGV.index('update') + 2).each_slice(2) do |flag, assignment|
    abort 'unexpected update' unless flag == '--set-metadata'
    key, value = assignment.split('=', 2)
    records.fetch(id).fetch('metadata')[key] = value
  end
  File.write(ENV.fetch('BF_GATE_STORE'), JSON.generate(records))
else
  abort "unexpected gc invocation: #{ARGV.join(' ')}"
end
FAKE
chmod +x "$GC_BIN"
t_status 'authorization change selects a passing security review plan' 0 env GC_BEAD_ID=triage-step \
  ruby "$T_ROOT/commands/review-sweep/check.rb" "$city" demo
t_status 'security lane routes to the dedicated strong Security Reviewer' 0 jq -e \
  'index("security_reviewer=demo/bulletfarm.reviewer-security-strong") and index("select_security=true")' "$BF_GATE_COOK"
t_status 'other lanes retain the independent general reviewer pool' 0 jq -e \
  'index("reviewer=demo/bulletfarm.reviewer-strong")' "$BF_GATE_COOK"
t_status 'selected lane and immutable revision are retained for audit' 0 jq -e \
  '(."review-1".metadata["bf.review_lanes"]=="[\"security\"]") and ((."review-1".metadata["bf.triage_digest"]|length)==64)' "$BF_GATE_STORE"
t_eq 'the run records what the review covers and why' 'full/the branch was rebased and its diff changed' \
  "$(jq -r '."review-1".metadata | "\(.["bf.review_scope"])/\(.["bf.review_scope_reason"])"' "$BF_GATE_STORE")"

# A known-bad external change exercises the same security receipt and pinned-head checks.
known="$T_SCRATCH/known-bad"
mkdir -p "$known"
git init -q "$known"
printf 'import subprocess\nsubprocess.run(user_command)\n' > "$known/runner.py"
git -C "$known" add runner.py
git -C "$known" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Safe fixture'
printf 'import subprocess\nsubprocess.run(user_command, shell=True)\n' > "$known/runner.py"
git -C "$known" diff > "$T_SCRATCH/security.diff"
known_head="$(git -C "$known" rev-parse HEAD)"
jq -n --arg head "$known_head" '{receipt:"bulletfarm/review-findings/v1",review_id:"external-review",head_sha:$head,lane:"security",status:"done",findings:[{file:"runner.py",line:2,side:"new",severity:"high",claim:"Untrusted command text is executed by a shell.",impact:"An attacker controlling user_command can execute arbitrary commands with the target process privileges.",evidence:"The changed call passes user_command to subprocess.run with shell=True.",suggested_fix:"Use a fixed argument array with shell=False and validate the permitted command."}]}' > "$T_SCRATCH/security.json"
t_contains 'synthetic security fixture contains the known-bad shell call' 'subprocess.run(user_command, shell=True)' "$(cat "$T_SCRATCH/security.diff")"
t_status 'external security finding binds impact to the pinned revision' 0 \
  ruby "$T_ROOT/agents/reviewer/check.rb" "$T_SCRATCH/security.json" external-review "$known_head" security
t_status 'known-bad shell call produces a blocking security finding' 0 jq -e \
  '.head_sha==$head and .findings[0].severity=="high" and (.findings[0].impact|contains("execute arbitrary commands"))' \
  --arg head "$known_head" "$T_SCRATCH/security.json"
t_done
