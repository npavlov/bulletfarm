require 'open3'
require 'optparse'
require_relative '../../lib/run-workflow'
require_relative '../../lib/run-publication'
require_relative 'units'

# Continue a feature run from where it stopped, keeping its provenance and the
# work already done. Six cases:
#
#   - dispatch recorded the run but did not start it: finish starting it
#     (`bulletfarm dispatch --resume`);
#   - a design revision was decided, by the review or by a person, and the
#     Architect's work was never queued: queue it;
#   - the change was published and recorded, and the run was never closed:
#     close it;
#   - a resume was cut off between making its workflow the run's current one
#     and releasing the step this verb holds in it: release it;
#   - a unit of the design was blocked or failed: start that unit again
#     (units.rb), while the workflows that wait for it stay as they are;
#   - a step of the run's current workflow finished failed: re-create that
#     step's work.
#
# gc 1.5.1 cannot reopen a graph workflow that finished failed. Resume cooks a
# new workflow holding only the steps still to do, attached to a fresh resume
# record of the run, and makes it the run's current workflow; the failed one
# stays as history. When the failed step's agent work was already verified
# (the role gate recorded bf.verified_head) only publication failed, and the
# new workflow is a parked publication step that this verb closes itself, so
# Gas City runs the publication gate on that revision and no agent works. A
# Solo step whose committed work only needs its gate is handed over the same way.
class RunResume < DesignFlow
  include RunWorkflow
  include UnitResume
  include RunPublication

  # The workflow the run is in, by its recorded phase. The control center
  # reads failures the same way (run_failure.go).
  CURRENT = [['plan_workflow', %w[preparing queuing planning awaiting_answers]],
             ['review_workflow', %w[reviewing]],
             ['build_workflow', %w[approved implementing testing integrating updating draft]]].freeze
  # What each resume does, and whether it starts agent work.
  ACTIONS = {
    'publish' => [false, 'the publication gate runs again on the verified run branch; no agent works'],
    'integrate' => [true, 'the Integrator merges the passed units again'],
    'solo' => [true, 'Solo implements the spec again, then the Tester checks it when the run has one'],
    'solo_gate' => [true, "Solo's gate checks its committed work again, and Solo works only if the gate refuses"],
    'test' => [true, 'the Tester checks the passing Solo revision again'],
    'merge' => [true, 'the Integrator, or Solo in a direct run, finishes merging the target branch'],
    'replan' => [true, 'the Architect writes a new design revision'],
    'close' => [false, 'the run is finished: its change was already published, and no agent works'],
    'queue_plan' => [true, 'the Architect starts the design revision that was decided and never queued'],
    'review' => [true, 'an independent reviewer reviews the design again'],
  }.freeze

  def self.not_started?(meta)
    %w[preparing queuing].include?(meta['bf.phase']) &&
      meta['bf.plan_workflow'].to_s.empty? && meta['bf.build_workflow'].to_s.empty?
  end

  # The failed step of the current workflow: [workflow key, root id, step, reason].
  def failed_step
    key, = CURRENT.find { |_, phases| phases.include?(field('phase')) }
    root = key && @meta["bf.#{key}"].to_s
    raise "nothing to resume: run #{@run} is #{field('phase').tr('_', ' ')} and no step failed" if root.to_s.empty?
    failed = rows('--metadata-field', "gc.root_bead_id=#{root}").select do |row|
      m = row.fetch('metadata', {}) || {}
      %w[ralph retry].include?(m['gc.kind']) && row['status'] == 'closed' && m['gc.outcome'] == 'fail'
    end
    raise "nothing to resume: no step of run #{@run}'s current workflow failed" if failed.empty?
    raise 'Gas City is still closing the failed workflow; resume once it has closed' unless record(root)['status'] == 'closed'
    last = failed.max_by { |row| row['closed_at'].to_s }.fetch('metadata')
    reason = last['gc.failure_reason'].to_s
    if reason.empty?
      log = JSON.parse(last['gc.attempt_log'] || '[]') rescue []
      reason = log.last.is_a?(Hash) ? log.last['reason'].to_s : ''
    end
    reason = reason.lines.map(&:strip).reject { |l| l.empty? || l.start_with?('gc bd:') }.last.to_s
    [key, root, last.fetch('gc.step_id').split('.').last, reason]
  end

  # Which work the failed step needs again, read from recorded facts only.
  def choose(key, step)
    case key
    when 'plan_workflow'
      raise 'a direct run has no design to plan' unless field('flow') == 'full'
      'replan'
    # A review of a design the operator corrected since would be spent in vain.
    when 'review_workflow' then corrections_pending? ? 'replan' : 'review'
    else
      if field('phase') == 'updating'
        return 'publish' if repaired_by_hand? || !@meta['bf.verified_head'].to_s.empty?
        return 'merge'
      end
      return 'publish' if %w[integrate solo test publish].include?(step) && !@meta['bf.verified_head'].to_s.empty?
      return 'integrate' if step == 'integrate' && field('flow') == 'full'
      return 'solo' if %w[clarify solo].include?(step) && field('flow') == 'direct'
      # Solo's receipt lists the criteria the Tester and the draft go by, so a
      # correction made since goes to Solo first.
      return corrected_since_solo? ? 'solo' : 'test' if step == 'test' && field('flow') == 'direct'
      raise "the #{step} step cannot be resumed; abort the run and dispatch the spec again"
    end
  end

  # The run's worktree holds a finished merge the gate has not refused: a
  # person committed it, or a repair of the refused one. The publication gate
  # checks that revision, and no agent works.
  def repaired_by_hand?
    git = ['git', '-C', @tree]
    return false if Open3.capture2e(*git, 'rev-parse', '-q', '--verify', 'MERGE_HEAD').last.success?
    return false unless command(*git, 'status', '--porcelain', '--untracked-files=all').empty?
    head = command(*git, 'rev-parse', 'HEAD').strip
    return false if head == @meta['bf.update_rejected_head']
    return false unless %w[update_base update_target].all? { |key| system(*git, 'merge-base', '--is-ancestor', field(key), head) }
    update('verified_head' => head)
    true
  end

  # One durable record per resume round. It is also the attach point of the
  # workflow the round cooks, so a retry after an interruption reuses both.
  def resume_record(round, action, step, from)
    id = "#{@run}-resume-#{round}"
    attrs = {'bf.run_id' => @run, 'bf.kind' => 'resume_request', 'bf.resume_action' => action,
             'bf.resume_step' => step, 'bf.resume_from' => from}
    old = rows('--id', id)
    if old.empty?
      # Only a round that cooks its own workflow attaches it here; the record
      # of any other round is history from the start.
      status = %w[publish integrate test merge].include?(action) ? 'open' : 'closed'
      command(*@bd, 'create', "Resume #{@run}, round #{round}: #{step}", '--id', id, '--silent', '--status', status,
              '--metadata', JSON.generate(attrs))
    elsif attrs.any? { |k, v| old.first.fetch('metadata', {})[k] != v }
      raise 'an interrupted resume of this run recorded a different step; resume again once its workflow ends'
    end
    id
  end

  # The round to record. A round whose workflow failed in its turn is history,
  # even when its number was never written on the run: a new one follows it.
  def next_round(from)
    round = @meta.fetch('bf.resume_generation', '0').to_i + 1
    loop do
      old = rows('--id', "#{@run}-resume-#{round}").first or return round
      return round if (old.fetch('metadata', {}) || {})['bf.resume_from'] == from
      round += 1
    end
  end

  # Refuse before anything is written, naming what must be redone.
  def check(action)
    case action
    when 'publish'
      # The verified revision is what the publication gate publishes.
      # Anything else on the run branch would reach the forge unverified.
      verified = field('verified_head')
      head = command('git', '-C', @tree, 'rev-parse', 'HEAD').strip
      unless head == verified
        raise "the run branch moved from its verified revision #{verified} to #{head}, so its work must be verified " \
          "again. Restore the branch to #{verified} (git -C #{@tree} reset --hard #{verified}) and resume, " \
          'or abort the run and dispatch the spec again'
      end
      unless command('git', '-C', @tree, 'status', '--porcelain', '--untracked-files=all').empty?
        raise "the run worktree #{@tree} has uncommitted changes; remove them and resume"
      end
      unless field('phase') == 'updating' || File.file?(field('publish_body'))
        raise 'the verified draft description is missing; abort the run and dispatch the spec again'
      end
    when 'integrate'
      raise 'this run predates specialist crews; abort it and dispatch the spec again' unless crew_policy == 'specialists'
      raise 'not every unit passed, so integration cannot run again' unless unit_members.all? { |row| passed?(row) }
    when 'test'
      raise 'Solo has not passed, so there is nothing to test' if @meta['bf.solo_head'].to_s.empty?
    end
  end

  def resume_publish(source)
    root = cook_publication(source)
    # The gate publishes only for the run's current workflow: record it first.
    update('build_workflow' => root, 'resume_release' => root)
    release_publish(root)
  end

  def release_publish(root)
    release_publication(root, 'Resumed: publish the verified run branch')
  end

  # Solo's last attempt finished and committed its work: a gate that stopped for
  # a cause outside it checks that work again before any agent does. The record
  # keeps the decision, so an interrupted resume goes on with the same one.
  def resume_solo(source, round, failed_root)
    path = record(source).fetch('metadata')['bf.resume_receipt']
    if path.nil?
      path = finished_work(failed_root).to_s
      command(*@bd, 'update', source, '--set-metadata', "bf.resume_receipt=#{path}")
    end
    queue_direct(resume: round, handoff: !path.empty?)
    return 'solo' if path.empty?
    release_solo(field('build_workflow'), path)
  end

  # The receipt of Solo's last attempt, when its gate alone can decide. Work the
  # operator corrected the spec or an answer on top of is Solo's again.
  def finished_work(root)
    return if corrected_since_solo? && command('git', '-C', @tree, 'rev-parse', 'HEAD').strip == @meta['bf.questions_commit']
    attempt = attempts(workflow_steps(root), 'solo').last or return
    path = File.join(receipts, "#{attempt.fetch('id')}.json")
    receipt = read_receipt(path)
    path if receipt && gate_can_check?(receipt, attempt, 'implement', {'bf.worktree' => @tree})
  end

  def release_solo(root, receipt)
    steps = workflow_steps(root)
    hand_over(attempts(steps, 'solo').first, receipt, {'bf.receipt_dir' => receipts})
    held = steps.find { |row| row.fetch('metadata')['gc.step_id'].to_s.end_with?('.handoff') } || raise('the resumed workflow has no handoff step')
    command(*@bd, 'close', held.fetch('id'), '--reason', "Resumed: check Solo's committed work") unless held['status'] == 'closed'
    'solo_gate'
  end

  # A resume that was cut off after it made its workflow the run's current one.
  # Nothing failed there; the step it holds still waits for this verb.
  def resume_release
    root = @meta['bf.resume_release'].to_s
    return if root.empty? || root != @meta['bf.build_workflow'] || record(root)['status'] == 'closed'
    round = @meta.fetch('bf.resume_generation', '0').to_i
    round += 1 while rows('--id', "#{@run}-resume-#{round + 1}").any?
    plan = record("#{@run}-resume-#{round}").fetch('metadata')
    action = plan.fetch('bf.resume_action')
    if action == 'solo' then action = release_solo(root, plan.fetch('bf.resume_receipt'))
    else release_publish(root)
    end
    update('resume_generation' => round, 'resume_release' => '')
    resumed(action, plan.fetch('bf.resume_step'))
  end

  def resume_merge(source)
    update('build_workflow' => cook_merge(source, field('update_base'), field('update_target')))
  end

  def resume_integrate(source)
    root = cook(source, 'bulletfarm-reintegrate', 'integrator' => "#{@name}/bulletfarm.integrator",
                'integrate_gate' => install_gate('integrator'), 'run_id' => @run, 'worktree' => @tree,
                'spec_dir' => @spec, 'receipt_dir' => receipts, 'unit_convoy' => field('unit_convoy'))
    update('build_workflow' => root)
  end

  def resume_test(source)
    root = cook(source, 'bulletfarm-retest', 'tester' => "#{@name}/bulletfarm.tester",
                'tester_gate' => install_gate('tester'), 'run_id' => @run, 'worktree' => @tree,
                'spec_dir' => @spec, 'receipt_dir' => receipts)
    update('build_workflow' => root, 'phase' => 'testing')
  end

  # The run is between two designs: its revision number, note and phase say
  # that the Architect works next, and whoever wrote them holds the run's lock
  # until that work is queued. Reading this under the lock means it was cut off.
  # The number stays, so repeating this queues the same round (queue_architect).
  def resume_replanning
    return unless field('flow') == 'full' && field('phase') == 'replanning'
    queue_architect
    resumed('queue_plan', 'plan')
  end

  # The publication gate recorded the change and was cut off before it closed
  # the run. A checkout that moved on since holds work the failed step's own
  # resume decides about.
  def resume_published
    return unless field('phase') == 'draft' && recorded_publication && checkout_at?(field('published_head'))
    close_published
    resumed('close', 'publish')
  end

  def resumed(action, step)
    tokens, summary = ACTIONS.fetch(action)
    state.merge('resumed' => {'queue_plan' => 'replan', 'close' => 'publish', 'solo_gate' => 'solo'}.fetch(action, action), 'resumed_step' => step,
                'spends_tokens' => tokens, 'summary' => summary)
  end

  def resume
    continued = resume_units || resume_replanning || resume_published || resume_release
    return continued if continued
    key, root, step, reason = failed_step
    action = choose(key, step)
    check(action)
    round = next_round(root)
    source = resume_record(round, action, step, root)
    case action
    when 'publish' then resume_publish(source)
    when 'integrate' then resume_integrate(source)
    when 'merge' then resume_merge(source)
    when 'test' then resume_test(source)
    when 'solo' then action = resume_solo(source, round, root)
    when 'review' then queue_design_review(resume: round)
    when 'replan'
      note = "Resume after the failed #{step} step of the previous design revision."
      note += " #{reason}" unless reason.empty?
      note = ([note] + correction_lines(design_answers_revision)).join("\n") if corrections_pending?
      update('replan_note' => note, 'plan_generation' => Integer(field('plan_generation')) + 1,
             'design_reviewed_sha256' => '', 'phase' => 'replanning')
      queue_architect
    end
    update('resume_generation' => round, 'resume_release' => '')
    resumed(action, step)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, name, rig, base, json = ARGV.shift(5)
    OptionParser.new.parse!(ARGV)
    raise OptionParser::InvalidArgument, 'expected one run' unless ARGV.size == 1
    run = ARGV.first
    raise OptionParser::InvalidArgument, 'invalid run id' unless run.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    flow = RunResume.new(city, name, rig, base, run)
    item = flow.record(run)
    meta = item.fetch('metadata', {}) || {}
    raise "expected a feature run on rig #{name}" unless item['issue_type'] == 'convoy' && meta['bf.rig'] == name &&
      %w[full direct].include?(meta['bf.flow'])
    raise "run #{run} is finished; rework reopens a published run" if item['status'] == 'closed'
    raise "run #{run} was aborted" if meta['bf.abort_requested'].to_s == 'true'
    if RunResume.not_started?(meta)
      # Dispatch recorded the run but did not start it: finish starting it
      # from its recorded spec, flow and starting commit.
      out, err, status = Open3.capture3(File.expand_path('../../bin/bulletfarm', __dir__), '--city', city, '--rig', name,
                                        'dispatch', '--resume', run, '--json')
      STDERR.write(err)
      exit(status.exitstatus || 1) unless status.success?
      result = JSON.parse(out).merge('resumed' => 'start', 'resumed_step' => 'dispatch', 'spends_tokens' => true,
                                     'summary' => 'the run started from its recorded settings')
    else
      result = flow.with_run(flows: %w[full direct]) { flow.resume }
    end
    puts(json == '1' ? JSON.generate(result) : "Run #{run} resumed (#{result.fetch('resumed_step')}): #{result.fetch('summary')}.")
  rescue OptionParser::ParseError => e
    warn "resume: #{e.message}"
    exit 2
  rescue StandardError => e
    warn "resume: #{e.message}"
    exit 1
  end
end
