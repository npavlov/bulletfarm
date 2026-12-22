require 'json'

# A round reopens a finished run whose change is published: a rework
# (commands/rework) or an update from the target branch (commands/update).
# Each round keeps a record bead, RUN-rework-N or RUN-update-N, holding the
# run's metadata as the round found it. Aborting the round puts that back
# (commands/abort): the run is finished again at its published revision.
module RunRound
  STATE = 'bf.previous_state'
  # Written when a round is aborted, for the operator to read; the next round
  # clears it.
  NOTE = 'bf.round_aborted'
  # The revision the publication gate was about to push, written before it
  # pushes and cleared once the publication is recorded. It outlives an aborted
  # round: a push that was cut off is recognised by it (lib/run-publication.rb).
  PUSHING = 'bf.publishing_head'
  # Numbers that name beads. They only grow, so that a later round never meets
  # the beads of an aborted one.
  COUNTERS = %w[bf.update_generation bf.resume_generation].freeze
  # What the rounds of packs that recorded no STATE wrote on the run.
  UPDATE_WROTE = %w[rework_base build_workflow verified_head unverified_gate blocked_unit abort_requested abort_finished
                    update_base update_target update_rejected_head].map { |key| "bf.#{key}" }.freeze
  REWORK_WROTE = %w[rework_base build_workflow verified_head unverified_gate blocked_unit abort_requested abort_finished
                    rework_generation rework_note rework_units replan_note implementation_base unit_convoy crew_start
                    crew_workflows solo_head solo_receipt tester_receipt plan_workflow plan_assignment review_workflow
                    review_assignment review_design_sha256 design_reviewed_sha256 design_review_verdict design_review_reason
                    design_review_summary design_review_receipt approval_id publish_title publish_body]
                 .map { |key| "bf.#{key}" }.freeze

  module_function

  # What a round's record bead keeps of the run it reopens. The verification
  # is large and has a key of its own, so that it is not escaped twice: the
  # metadata has to fit in one command argument.
  def evidence(meta)
    before = meta.select { |key, value| key.start_with?('bf.') && !value.nil? }
    verification = before.delete('bf.verification')
    record = {STATE => JSON.generate(before)}
    record['bf.previous_verification'] = verification if verification
    record
  end

  def aborted_reworks(meta)
    JSON.parse(meta['bf.aborted_reworks'] || '[]').map(&:to_i)
  end

  # Whether a unit bead's work was discarded with its aborted rework.
  def discarded?(unit, run)
    aborted_reworks(run).include?(unit['bf.rework_generation'].to_i)
  end

  def next_rework(meta)
    ([meta['bf.rework_generation'].to_i] + aborted_reworks(meta)).max + 1
  end

  def next_plan(meta)
    [meta['bf.plan_generation'].to_i, meta['bf.last_plan_generation'].to_i].max + 1
  end

  # The round an unfinished published run is in, or nil: a run without a
  # published revision, or one already back at it. A run an older pack aborted
  # during a round is still in it.
  def current(meta)
    return unless meta['bf.published_head'].to_s.match?(/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/) &&
      meta['bf.pr_number'].to_i.positive? && !meta['bf.pr_url'].to_s.empty? && meta['bf.phase'] != 'draft'
    base = meta['bf.update_base'].to_s
    kind = !base.empty? && base == meta['bf.rework_base'] ? 'update' : 'rework'
    number = meta["bf.#{kind}_generation"].to_i
    {kind: kind, number: number} if number.positive?
  end

  # What to write on the run to end ROUND: METADATA as it was before, keys the
  # round added set to null. RECORDS maps record bead IDs to their metadata.
  def restored(run, meta, round, records)
    record = records.fetch("#{run}-#{round[:kind]}-#{round[:number]}", {})
    if record[STATE]
      before = JSON.parse(record[STATE])
      before['bf.verification'] = record['bf.previous_verification'] if record['bf.previous_verification']
    else
      before = recovered(run, meta, round, records, record)
    end
    attrs = meta.keys.select { |key| key.start_with?('bf.') }.to_h { |key| [key, nil] }
    attrs.merge!(before)
    [*COUNTERS, PUSHING].each { |key| attrs[key] = meta[key] unless meta[key].to_s.empty? }
    attrs['bf.last_plan_generation'] = (next_plan(meta) - 1).to_s if meta['bf.plan_generation'].to_i.positive?
    if round[:kind] == 'rework'
      attrs['bf.aborted_reworks'] = JSON.generate((aborted_reworks(meta) + [round[:number]]).uniq.sort)
    end
    attrs.merge('bf.phase' => 'draft', NOTE => "#{round[:kind]} #{round[:number]}",
                'bf.abort_requested' => nil, 'bf.abort_finished' => nil, 'gc.outcome' => nil)
  end

  # The same for a round an older pack started: its record names only some of
  # the previous values. What it does not name is dropped, or read from the
  # published revision.
  def recovered(run, meta, round, records, record)
    head = meta['bf.published_head']
    wrote = round[:kind] == 'update' ? UPDATE_WROTE : REWORK_WROTE
    before = meta.reject { |key, value| value.nil? || wrote.include?(key) }
    record.each { |key, value| before["bf.#{key.delete_prefix('bf.previous_')}"] = value if key.start_with?('bf.previous_') && !value.nil? }
    before['bf.verified_head'] = head
    before.delete('bf.verification') unless verified_head(meta['bf.verification']) == head
    return before if round[:kind] == 'update'
    before['bf.implementation_base'] = meta['bf.start_commit'] if meta['bf.start_commit']
    earlier = records["#{run}-rework-#{round[:number] - 1}"] || {}
    %w[rework_generation rework_base rework_note rework_units replan_note implementation_base].each do |key|
      before["bf.#{key}"] = earlier["bf.#{key}"] if earlier["bf.#{key}"]
    end
    # The record holds the revision number this rework planned with.
    if record['bf.plan_generation'] && meta['bf.flow'] == 'full'
      planned = JSON.parse(record['bf.rework_units'] || '[]').empty?
      before['bf.plan_generation'] = (record['bf.plan_generation'].to_i - (planned ? 1 : 0)).to_s
    end
    accepted = record['bf.previous_design_reviewed_sha256'].to_s
    if !accepted.empty? && accepted != meta['bf.design_sha256']
      before.merge!('bf.design_sha256' => accepted, 'bf.design_commit' => head)
    end
    before
  end

  def verified_head(verification)
    JSON.parse(verification.to_s)['head']
  rescue JSON::ParserError
    nil
  end
end
