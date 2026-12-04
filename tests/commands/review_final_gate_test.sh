# Exercise the final and publication steps through the same exec check Gas City runs.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
work="$city/.gc/bulletfarm/reviews/demo/review-1"
mkdir -p "$work/findings" "$work/inputs/checkout" "$T_SCRATCH/bin" "$T_SCRATCH/requests"
export BF_GATE_STORE="$T_SCRATCH/store" GC_BIN="$T_SCRATCH/bin/gc"
cat > "$GC_BIN" <<'FAKE'
#!/usr/bin/env ruby
require 'json'
op, id, *fields = ARGV.drop(5)
path = ENV.fetch('BF_GATE_STORE')
records = JSON.parse(File.read(path))
case op
when 'show' then puts JSON.generate([records.fetch(id)])
when 'update'
  fields.each_slice(2) do |flag, assignment|
    abort unless flag == '--set-metadata'
    key, value = assignment.split('=', 2)
    records.fetch(id).fetch('metadata')[key] = value
  end
  File.write(path, JSON.generate(records))
else abort
end
FAKE
chmod +x "$GC_BIN"
git init -q "$work/inputs/checkout"
printf 'return []\n' > "$work/inputs/checkout/service"
git -C "$work/inputs/checkout" add service
git -C "$work/inputs/checkout" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Fixture'
sha="$(git -C "$work/inputs/checkout" rev-parse HEAD)"
ruby - "$T_ROOT" "$work" "$sha" <<'RUBY' || exit 1
root, work, head = ARGV
require File.join(root, 'agents/review-final/check')
write = ->(path, data) { File.write(File.join(work, path), JSON.generate(data)) }
digest = ->(data) { Digest::SHA256.hexdigest(JSON.generate(data)) }
id = 'review-1'
identity = {'review_id'=>id, 'head_sha'=>head, 'status'=>'done'}
lanes = %w[correctness tests]
triage = identity.merge('receipt'=>'bulletfarm/review-triage/v1', 'risk'=>'ordinary', 'tier'=>'standard',
  'lanes'=>lanes.map { |lane| {'lane'=>lane, 'reason'=>'Return values changed.'} })
write.call('triage.json', triage)
intake = {'bf.forge'=>'gitlab', 'bf.repository'=>'example-group/tools/widgets', 'bf.host'=>'gitlab.com',
  'bf.head_sha'=>head, 'bf.mode'=>'report', 'bf.change_number'=>7, 'bf.max_inline_comments'=>5,
  'bf.triage_digest'=>digest.call(triage), 'bf.lane_workflow_id'=>'lane-root'}
receipts = lanes.map do |lane|
  finding = {'file'=>'service', 'line'=>1, 'side'=>'new', 'severity'=>'high', 'claim'=>'The result is empty.',
    'evidence'=>'The return is unconditional.', 'suggested_fix'=>'Return the input.'}
  items = [finding]
  items << finding.merge('claim'=>'The exception case lacks documentation.') if lane == 'tests'
  receipt = identity.merge('receipt'=>'bulletfarm/review-findings/v1', 'lane'=>lane, 'findings'=>items)
  write.call("findings/#{lane}.json", receipt)
  intake["bf.lane_digest.#{lane}"] = digest.call(receipt)
  receipt
end
threads = [{'id'=>'gitlab-note:23', 'body'=>'Please document the exception case.'}]
write.call('discussions.json', threads)
write.call('inputs/changes.json', [{'path'=>'service', 'old_path'=>'service'}])
final = identity.merge('receipt'=>'bulletfarm/review-final/v1', 'input_digest'=>WitnessDecisions.inputs(receipts, threads)['input_digest'],
  'groups'=>[{'sources'=>%w[correctness:1 tests:1], 'decision'=>'confirmed', 'severity'=>'high', 'confidence'=>'high',
    'reason'=>'The pinned implementation unconditionally returns an empty list.', 'claim'=>'Nonempty input is discarded.',
    'suggested_fix'=>'Return the input.', 'proof'=>{'source'=>'file', 'path'=>'service', 'line'=>1, 'quote'=>'return []'}},
    {'sources'=>['tests:2'], 'decision'=>'already_discussed', 'discussion_id'=>'gitlab-note:23',
    'reason'=>'An existing note requests documentation of the same case.'}])
write.call('final.json', final)
records = {id=>{'id'=>id, 'metadata'=>intake}, 'lane-root'=>{'status'=>'closed', 'metadata'=>{'gc.outcome'=>'pass'}}}
%w[final publish].each do |phase|
  records[phase] = {'metadata'=>{'bf.review_id'=>id, 'bf.rig'=>'demo', 'bf.workspace'=>work, 'bf.review_phase'=>phase}}
end
File.write(ENV.fetch('BF_GATE_STORE'), JSON.generate(records))
RUBY
gate() { GC_BEAD_ID="$1" ruby "$T_ROOT/commands/review-sweep/check.rb" "$city" demo; }
t_status "unsealed final review cannot publish" 1 gate publish
t_status "independent decision binds source and every candidate" 0 gate final
t_status "report-only publication consumes verified result" 0 gate publish
t_status "two specialists and a prior human thread produce one report item" 0 jq -e \
  '(.comments|length)==1 and (.comments[0].body|contains("Nonempty input is discarded."))' "$work/report.json"
t_status "report status retained" 0 jq -e '."review-1".metadata["bf.posted"]=="false"' "$BF_GATE_STORE"
export BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/gitlab" BF_FAKE_SCENARIO=label_add BF_FAKE_STATE="$T_SCRATCH/requests"
touch "$BF_FAKE_STATE/calls"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/glab"
export PATH="$T_SCRATCH/bin:$PATH"
jq '."review-1".metadata["bf.mode"]="post"' "$BF_GATE_STORE" > "$T_SCRATCH/post"
mv -f "$T_SCRATCH/post" "$BF_GATE_STORE"
t_status "new human thread requires fresh verification" 1 gate publish
t_contains "tells operator why approval expired" "human discussions changed" "$T_OUT"
t_not_contains "discussion change blocks every mutation" " POST " "$(cat "$BF_FAKE_STATE/calls")"
mv -f "$work/final.json" "$work/saved.json"
t_status "pre-upgrade workflow fails closed" 1 gate publish
t_contains "legacy workflow explains recovery" "fresh manual review" "$T_OUT"
jq '.groups[0].claim="Changed after final gate."' "$work/saved.json" > "$work/final.json"
t_status "changed final receipt fails closed" 1 gate publish
t_contains "final digest gate rejects the changed claim" "has not passed" "$T_OUT"
t_done
