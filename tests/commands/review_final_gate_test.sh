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
  sleep 60 if ENV['BF_GATE_HANG'] && fields.any? { |f| f.start_with?('bf.lane_digest.') }
  # bd refuses to close an issue with an open blocker unless forced.
  forced = fields.delete('--force')
  fields.each_slice(2) do |flag, assignment|
    if flag == '--status'
      abort 'cannot close: blocked by an open issue' if records.fetch(id)['blocked'] && !forced
      records.fetch(id)['status'] = assignment
      next
    end
    abort unless flag == '--set-metadata'
    key, value = assignment.split('=', 2)
    # bd 1.3.4 refuses keys outside this pattern; the fake must too.
    abort %(validation failed: invalid metadata key "#{key}") unless key =~ /\A[a-zA-Z_][a-zA-Z0-9_.\/]*\z/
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
printf '%s\n' 'diff --git a/service b/service' '--- a/service' '+++ b/service' '@@ -1 +1 @@' '-return input' '+return []' > "$work/inputs/diff.patch"
ruby - "$T_ROOT" "$work" "$sha" <<'RUBY' || exit 1
root, work, head = ARGV
require 'fileutils'
require File.join(root, 'agents/review-final/check')
write = ->(path, data) { File.write(File.join(work, path), JSON.generate(data)) }
digest = ->(data) { Digest::SHA256.hexdigest(JSON.generate(data)) }
id = 'review-1'
identity = {'review_id'=>id, 'head_sha'=>head, 'status'=>'done'}
lanes = %w[correctness security]
triage = identity.merge('receipt'=>'bulletfarm/review-triage/v2', 'risk'=>'ordinary', 'tier'=>'standard',
  'lanes'=>lanes.map { |lane| {'lane'=>lane, 'reason'=>'Return values changed.'} }, 'contracts'=>[])
write.call('triage.json', triage)
intake = {'bf.forge'=>'gitlab', 'bf.repository'=>'example-group/tools/widgets', 'bf.host'=>'gitlab.com',
  'bf.head_sha'=>head, 'bf.mode'=>'report', 'bf.change_number'=>7, 'bf.max_inline_comments'=>5,
  'bf.triage_digest'=>digest.call(triage), 'bf.lane_workflow_id'=>'lane-root'}
receipts = lanes.map do |lane|
  finding = {'file'=>'service', 'line'=>1, 'side'=>'new', 'severity'=>'high', 'claim'=>'The result is empty.',
    'impact'=>'Nonempty requests lose their result.', 'evidence'=>'The return is unconditional.', 'suggested_fix'=>'Return the input.'}
  items = [finding]
  items << finding.merge('claim'=>'The exception case lacks documentation.', 'impact'=>'Operators lack an exception example.') if lane == 'security'
  items << finding.merge('severity'=>'low', 'claim'=>'A stale status remains for one extra render.',
    'impact'=>'One operator briefly sees the previous status.', 'evidence'=>'The status is refreshed after rendering.',
    'suggested_fix'=>'Refresh before rendering.')
  items << finding.merge('claim'=>'A cache might discard the result.', 'impact'=>'A hypothetical cache could lose data.',
    'evidence'=>'No cache has been traced.', 'suggested_fix'=>'Investigate caching.')
  receipt = identity.merge('receipt'=>'bulletfarm/review-findings/v1', 'lane'=>lane, 'findings'=>items)
  write.call("findings/#{lane}.json", receipt)
  intake["bf.lane_digest.#{lane}"] = digest.call(receipt)
  receipt
end
threads = [{'id'=>'gitlab-note:23', 'body'=>'Please document the exception case.'}]
write.call('discussions.json', threads)
write.call('inputs/changes.json', [{'path'=>'service', 'old_path'=>'service'}])
final = identity.merge('receipt'=>'bulletfarm/review-final/v1', 'input_digest'=>WitnessDecisions.inputs(receipts, threads)['input_digest'],
  'groups'=>[{'sources'=>%w[correctness:1 security:1], 'decision'=>'confirmed', 'severity'=>'high', 'confidence'=>'high',
    'reason'=>'The pinned implementation unconditionally returns an empty list.', 'claim'=>'Nonempty input is discarded.',
    'impact'=>'Nonempty requests lose their result.', 'suggested_fix'=>'Return the input.',
    'proof'=>{'source'=>'file', 'path'=>'service', 'line'=>1, 'quote'=>'return []'}},
    {'sources'=>['security:2'], 'decision'=>'already_discussed', 'discussion_id'=>'gitlab-note:23',
    'reason'=>'An existing note requests documentation of the same case.'},
    {'sources'=>['correctness:2', 'security:3'], 'decision'=>'confirmed',
    'severity'=>'low', 'confidence'=>'high', 'reason'=>'The render order is visible in the pinned source.',
    'claim'=>'A stale status remains for one extra render.', 'impact'=>'One operator briefly sees the previous status.',
    'suggested_fix'=>'Refresh before rendering.', 'proof'=>{'source'=>'file', 'path'=>'service', 'line'=>1, 'quote'=>'return []'}},
    {'sources'=>['correctness:3', 'security:4'], 'decision'=>'confirmed', 'severity'=>'high', 'confidence'=>'medium',
    'reason'=>'Both specialists repeat a cache premise that is not established by the pinned source.',
    'claim'=>'A cache might discard the result.', 'impact'=>'A hypothetical cache could lose data.',
    'suggested_fix'=>'Investigate caching.', 'proof'=>{'source'=>'file', 'path'=>'service', 'line'=>1, 'quote'=>'return []'}}])
write.call('final.json', final)
records = {id=>{'id'=>id, 'metadata'=>intake}, 'lane-root'=>{'status'=>'closed', 'metadata'=>{'gc.outcome'=>'pass'}}}
%w[final publish].each do |phase|
  records[phase] = {'metadata'=>{'bf.review_id'=>id, 'bf.rig'=>'demo', 'bf.workspace'=>work, 'bf.review_phase'=>phase}}
end
# A lane whose name has a hyphen, as two of the triage lanes do.
write.call('findings/concurrency-data.json', identity.merge('receipt'=>'bulletfarm/review-findings/v1', 'lane'=>'concurrency-data', 'findings'=>[]))
records['lane-hyphen'] = {'metadata'=>{'bf.review_id'=>id, 'bf.rig'=>'demo', 'bf.workspace'=>work,
  'bf.review_phase'=>'lane', 'bf.lane'=>'concurrency-data'}}
# A review whose docs lane blocked while its final review waits for the lanes.
blocked = {'receipt'=>'bulletfarm/review-findings/v1', 'review_id'=>'review-2', 'head_sha'=>head, 'lane'=>'docs',
  'status'=>'blocked', 'blocked_reason'=>"The generated reference\nis not in the checkout."}
other = File.join(File.dirname(work), 'review-2')
FileUtils.mkdir_p(File.join(other, 'findings'))
File.write(File.join(other, 'findings/docs.json'), JSON.generate(blocked))
File.write(File.join(other, 'triage.json'), JSON.generate('receipt'=>'bulletfarm/review-triage/v2', 'review_id'=>'review-2',
  'head_sha'=>head, 'status'=>'blocked', 'blocked_reason'=>'No confirmed profile.'))
File.write(File.join(other, 'final.json'), JSON.generate('receipt'=>'bulletfarm/review-final/v1', 'review_id'=>'review-2',
  'head_sha'=>head, 'status'=>'blocked', 'blocked_reason'=>'The checkout moved.'))
records['review-2'] = {'id'=>'review-2', 'metadata'=>intake.merge('bf.final_step'=>'waiting-final')}
records['waiting-final'] = {'status'=>'open', 'blocked'=>true, 'metadata'=>{}}
File.write(File.join(other, 'findings/security.json'), JSON.generate('receipt'=>'bulletfarm/review-findings/v1', 'review_id'=>'review-2',
  'head_sha'=>head, 'lane'=>'security', 'status'=>'done', 'findings'=>[]))
records['hung-control'] = {'metadata'=>{'gc.check_timeout'=>'4s'}}
{'hung-lane'=>{'bf.review_phase'=>'lane', 'bf.lane'=>'security', 'gc.logical_bead_id'=>'hung-control'}, 'blocked-triage'=>{'bf.review_phase'=>'triage'}, 'blocked-lane'=>{'bf.review_phase'=>'lane', 'bf.lane'=>'docs'},
 'missing-lane'=>{'bf.review_phase'=>'lane', 'bf.lane'=>'tests'}, 'blocked-final'=>{'bf.review_phase'=>'final'}}.each do |step, fields|
  records[step] = {'metadata'=>fields.merge('bf.review_id'=>'review-2', 'bf.rig'=>'demo', 'bf.workspace'=>other)}
end
File.write(ENV.fetch('BF_GATE_STORE'), JSON.generate(records))
RUBY
gate() { GC_BEAD_ID="$1" ruby "$T_ROOT/commands/review-sweep/check.rb" "$city" demo; }
review2() { jq -r ".\"review-2\".metadata[\"bf.review_failure\"] // \"none\"" "$BF_GATE_STORE"; }
forget() { jq 'del(."review-2".metadata["bf.review_failure"])' "$BF_GATE_STORE" > "$T_SCRATCH/forget" && mv -f "$T_SCRATCH/forget" "$BF_GATE_STORE"; }
t_status "a blocked triage refuses" 1 gate blocked-triage
t_eq "the review records why triage stopped it" 'Triage is blocked: No confirmed profile.' "$(review2)"
t_eq "gc skips the final review by the formula's scope" open "$(jq -r '."waiting-final".status' "$BF_GATE_STORE")"
forget
t_status "a blocked final review refuses" 1 gate blocked-final
t_eq "the review records why the final review stopped it" 'The final review is blocked: The checkout moved.' "$(review2)"
forget
t_status "a blocked lane refuses" 1 gate blocked-lane
t_eq "the review records why the lane stopped it, on one line" 'The docs lane is blocked: The generated reference is not in the checkout.' "$(review2)"
t_eq "the final review the lanes held is failed before any session takes it" 'closed/fail/hard' \
  "$(jq -r '."waiting-final"|[.status,.metadata["gc.outcome"],.metadata["gc.failure_class"]]|join("/")' "$BF_GATE_STORE")"
t_status "another lane failing afterwards refuses" 1 gate missing-lane
t_contains "the first reason is kept" 'The docs lane is blocked' "$(review2)"
# A gate gc would cut off ends the review itself, or the lost lane would
# release the final reviewer.
forget
jq '."waiting-final".status="open" | ."waiting-final".metadata={}' "$BF_GATE_STORE" > "$T_SCRATCH/reopen" && mv -f "$T_SCRATCH/reopen" "$BF_GATE_STORE"
t_status "a lane whose check hangs is refused before gc's timeout" 1 env BF_GATE_HANG=1 GC_BEAD_ID=hung-lane ruby "$T_ROOT/commands/review-sweep/check.rb" "$city" demo
t_eq "the review says so" 'The security lane failed: its check ran out of time' "$(review2)"
t_eq "and the final review it held does not start" closed/fail "$(jq -r '."waiting-final"|[.status,.metadata["gc.outcome"]]|join("/")' "$BF_GATE_STORE")"
t_status "a hyphenated lane records its digest under a valid metadata key" 0 gate lane-hyphen
t_status "the hyphenated lane digest uses underscores" 0 jq -e \
  '."review-1".metadata["bf.lane_digest.concurrency_data"] | length == 64' "$BF_GATE_STORE"
t_status "unsealed final review cannot publish" 1 gate publish
t_status "independent decision binds source and every candidate" 0 gate final
t_status "handoff contains only the verified actionable defect" 0 jq -e \
  '(.findings|length)==1 and .findings[0].claim=="Nonempty input is discarded." and .findings[0].impact=="Nonempty requests lose their result."' "$work/handoff.json"
t_not_contains "low-impact finding stays out of routine handoff" "stale status" "$(cat "$work/handoff.json")"
t_not_contains "repeated speculative finding stays out of routine handoff" "hypothetical cache" "$(cat "$work/handoff.json")"
t_status "complete security evidence remains available for audit" 0 jq -e \
  '(.groups|length)==4 and (.groups[0].sources|index("security:1")!=null) and any(.groups[];.confidence=="medium") and any(.groups[];.severity=="low")' "$work/final.json"
cp -f "$work/handoff.json" "$work/handoff.saved"
jq '.findings[0].claim="Changed downstream context."' "$work/handoff.json" > "$work/handoff.changed"
mv -f "$work/handoff.changed" "$work/handoff.json"
t_status "publication rejects changed downstream context" 1 gate publish
t_contains "handoff failure identifies fresh verification" "fresh manual review" "$T_OUT"
mv -f "$work/handoff.saved" "$work/handoff.json"
t_status "report-only publication consumes verified result" 0 gate publish
t_status "two specialists and a prior human thread produce one report item" 0 jq -e \
  '(.comments|length)==1 and (.comments[0].body|contains("Nonempty input is discarded."))' "$work/report.json"
t_not_contains "operator summary omits low-impact audit material" "stale status" "$(cat "$work/report.json")"
t_not_contains "operator summary omits repeated speculation" "hypothetical cache" "$(cat "$work/report.json")"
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
