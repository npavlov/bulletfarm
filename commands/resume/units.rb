require 'tempfile'
require_relative '../../lib/unit-needs'

# Continue the units of a full run that were blocked or failed.
#
# The unit's assignment and its success marker are still open, so the units
# that need it and the integration keep waiting in the workflows they already
# have. Resume cooks one bulletfarm-unit-resume workflow for each failed unit
# and no other. What it starts with comes from recorded facts:
#
#   - the last attempt left a finished receipt that still describes the
#     committed work: the step's gate checks that attempt again, and an agent
#     works only if it refuses;
#   - an executed test showed a mismatch: the Hand works again, then the Tester;
#   - otherwise the agent of the step that failed works again.
#
# Each round has a durable record (UNIT-resume-N), the attach point of its
# workflow. A round is complete once the workflow's handoff step is closed;
# an interrupted resume finds the record and goes on from there. The run stays
# `blocked` until every round has started. unit-failure.rb takes the run lock
# this verb holds, so a new failure is recorded after that.
module UnitResume
  include UnitNeeds

  FORMULA = 'bulletfarm-unit-resume'.freeze
  ROLES = {'implement' => 'implementer', 'test' => 'tester'}.freeze

  def unit_members
    ids = record(field('unit_convoy')).fetch('dependencies', []).select { |d| d['dependency_type'] == 'tracks' }.map { |d| d['id'] }
    units = rows('--metadata-field', "bf.run_id=#{@run}").select { |r| ids.include?(r['id']) }
    raise 'the unit convoy tracks assignments of another run' unless units.size == ids.size && !units.empty?
    units
  end

  def closed?(id)
    record(id)['status'] == 'closed'
  end

  # The unit's gate closes its assignment, then its success marker.
  def passed?(row)
    marker = row.fetch('metadata')['bf.success_gate']
    row['status'] == 'closed' && (marker.nil? || closed?(marker))
  end

  # nil when no unit needs the operator: the run stopped elsewhere, or nowhere.
  def resume_units
    return unless field('flow') == 'full' && %w[blocked implementing].include?(field('phase')) && @meta['bf.unit_convoy']
    blocked = field('phase') == 'blocked'
    unless crew_policy == 'specialists'
      raise 'this run predates specialist crews; abort it and dispatch the spec again' if blocked
      return
    end
    units = unit_members.to_h { |row| [row.fetch('metadata').fetch('bf.unit_id'), row] }
    work = units.values.reject { |row| passed?(row) }.map { |row| [row, unit_state(row, units)] }.select(&:last)
    return if work.empty? && !blocked
    closing = work.select { |_, state| state == :closing }.map { |row, _| row.fetch('metadata')['bf.unit_id'] }
    raise "Gas City is still closing the failed workflow of unit #{closing.join(', ')}; resume once it has closed" unless closing.empty?

    # Units that only lack their markers first: what still stops them is said
    # before anything is started.
    started = work.partition { |_, state| state.is_a?(Symbol) }.flatten(1).map do |row, state|
      case state
      when :passed then finish_unit(row)
      when :needs then start_from_needs(row, units)
      else start_round(row, state)
      end
    end
    # Also after an interruption that left only this to do.
    clear_marks(units.values)
    update('phase' => 'implementing')
    command(*@bd, 'update', @run, '--unset-metadata', 'bf.blocked_unit', '--unset-metadata', 'bf.blocked_reason')
    started = [['units', 'the units already resumed go on']] if started.empty?
    state.merge('resumed' => 'unit', 'resumed_step' => started.map(&:first).join(', '), 'spends_tokens' => true,
                'summary' => "#{started.map(&:last).join('; ')}. The units that need it and the integration follow")
  end

  # What an unfinished unit needs: nil (it waits or works), :passed (only its
  # markers are left), :needs (its branch could not be prepared), :closing, or
  # the round to start or complete.
  def unit_state(row, units)
    meta = row.fetch('metadata')
    return :passed if row['status'] == 'closed'
    return :needs if meta['bf.ready_gate'] && needs_verified?(row, units) && !closed?(meta['bf.ready_gate'])
    last = rounds(row).last
    root = last ? attached(last.fetch('id')) : drained_workflow(row)
    return last if last && (root.nil? || !handed_off?(root))
    return unless root
    workflow = record(root)
    if workflow['status'] != 'closed'
      return meta['bf.phase'] == 'failed' ? :closing : nil
    end
    return unless meta['bf.phase'] == 'failed' || workflow.fetch('metadata')['gc.outcome'] == 'fail'
    new_round(row, root)
  end

  def rounds(row)
    rows('--metadata-field', "bf.resume_member=#{row.fetch('id')}").sort_by { |r| r.fetch('metadata').fetch('bf.resume_round').to_i }
  end

  # The workflow gc's drain made for the unit.
  def drained_workflow(row)
    found = rows('--metadata-field', "gc.drain_member_id=#{row.fetch('id')}").select { |r| r.fetch('metadata')['gc.kind'] == 'workflow' }
    raise "unit #{row.fetch('metadata')['bf.unit_id']} has more than one workflow" if found.size > 1
    found.first && found.first.fetch('id')
  end

  def handoff(steps)
    steps.find { |r| r.fetch('metadata')['gc.step_id'] == "#{FORMULA}.handoff" } || raise('the resumed unit has no handoff step')
  end

  def workflow_steps(root)
    rows('--metadata-field', "gc.root_bead_id=#{root}")
  end

  def handed_off?(root)
    handoff(workflow_steps(root))['status'] == 'closed'
  end

  # The attempts of a step, the first one first.
  def attempts(steps, step)
    steps.select { |r| m = r.fetch('metadata'); ['', 'task'].include?(m['gc.kind'].to_s) && m['gc.step_id'] == step }
         .sort_by { |r| r.fetch('metadata')['gc.attempt'].to_i }
  end

  # Decide the next round from the workflow that failed and record it.
  def new_round(row, root)
    meta = row.fetch('metadata')
    unit = meta.fetch('bf.unit_id')
    steps = workflow_steps(root)
    control = steps.find { |r| m = r.fetch('metadata'); m['gc.kind'] == 'ralph' && ROLES.key?(m['gc.step_id']) && m['gc.outcome'] == 'fail' }
    raise "no failed step is recorded for unit #{unit}" unless control
    step = control.fetch('metadata').fetch('gc.step_id')
    attempt = attempts(steps, step).last
    path = attempt && File.join(meta.fetch('bf.receipt_dir'), "#{attempt.fetch('id')}.json")
    receipt = read_receipt(path)
    recheck = receipt && gate_can_check?(receipt, attempt, step, meta)
    # A Tester's evidence of a defect is work for the Hand.
    from = !recheck && step == 'test' && receipt && receipt.fetch('acceptance', []).any? { |a| a['result'] == 'fail' } ? 'implement' : step
    reason = [attempt && attempt.fetch('metadata')['gc.failure_reason'],
              (@meta['bf.blocked_reason'] if @meta['bf.blocked_unit'] == unit)].map(&:to_s).find { |r| !r.empty? }
    note = "The previous round stopped at its #{step} step"
    note += ": #{reason}" if reason
    note += "\nIts last receipt: #{path}" if receipt
    round = rounds(row).size + 1
    id = "#{row.fetch('id')}-resume-#{round}"
    attrs = {'bf.run_id' => @run, 'bf.kind' => 'resume_request', 'bf.resume_action' => 'unit', 'bf.resume_step' => step,
             'bf.resume_from' => root, 'bf.resume_member' => row.fetch('id'), 'bf.resume_round' => round.to_s,
             'bf.resume_start' => from, 'bf.resume_receipt' => recheck ? path : '', 'bf.resume_note' => note}
    command(*@bd, 'create', "Resume unit #{unit} of #{@run}, round #{round}: #{step}", '--id', id, '--silent',
            '--metadata', JSON.generate(attrs))
    record(id)
  end

  def read_receipt(path)
    return unless path && File.file?(path) && !File.symlink?(path)
    receipt = JSON.parse(File.read(path))
    receipt if receipt.is_a?(Hash) && receipt['acceptance'].then { |a| a.nil? || a.is_a?(Array) && a.all?(Hash) }
  rescue JSON::ParserError
    nil
  end

  # Whether the attempt finished its work and committed it, so that its gate
  # alone can decide. A person may have repaired a Hand's work since; a
  # Tester's evidence holds only for the revision it names.
  def gate_can_check?(receipt, attempt, step, meta)
    return false unless receipt['status'] == 'done' && receipt['bead_id'] == attempt.fetch('id')
    git = ['git', '-C', meta.fetch('bf.worktree')]
    return false unless command(*git, 'status', '--porcelain', '--untracked-files=all').empty?
    step == 'implement' || receipt['head_sha'] == command(*git, 'rev-parse', 'HEAD').strip
  end

  # Start a recorded round, or complete one that was interrupted.
  def start_round(row, round)
    meta, plan = row.fetch('metadata'), round.fetch('metadata')
    unit, from, source = meta.fetch('bf.unit_id'), plan.fetch('bf.resume_start'), plan['bf.resume_receipt'].to_s
    root = cook(round.fetch('id'), FORMULA, unit_vars(meta, from))
    # What reads a unit's workflow finds its assignment as in one of gc's drains.
    command(*@bd, 'update', root, '--set-metadata', "gc.drain_member_id=#{row.fetch('id')}")
    command(*@bd, 'update', row.fetch('id'), '--set-metadata', "bf.resume_note=#{plan.fetch('bf.resume_note')}", '--unset-metadata', 'bf.phase')
    steps = workflow_steps(root)
    hand_over(attempts(steps, from).first, source, meta) unless source.empty?
    gate = handoff(steps)
    command(*@bd, 'close', gate.fetch('id'), '--reason', 'The operator resumed the unit') unless gate['status'] == 'closed'
    who = from == 'test' ? 'the Tester' : 'the Hand'
    ["#{from} for unit #{unit}",
     source.empty? ? "#{who} works on unit #{unit} again" : "the gate checks the committed work of unit #{unit} again, and #{who} works only if it refuses"]
  end

  def unit_vars(meta, from)
    tested = meta['bf.tester'].to_s == 'true'
    raise 'only a tested unit resumes at its test' if from == 'test' && !tested
    {'parking' => "#{@name}/bulletfarm.unit-root", 'start' => from, 'tested' => tested ? 'yes' : 'no',
     'work_dir' => meta.fetch('bf.worktree'), 'implementer' => "#{@name}/bulletfarm.#{meta.fetch('bf.implementation_role')}",
     'unit_gate' => install_unit_gate('install'), 'tester' => "#{@name}/bulletfarm.tester",
     'tester_gate' => install_unit_gate('install-tester')}
  end

  def install_unit_gate(mode)
    command('/bin/bash', File.expand_path('../../lib/unit-gate.sh', __dir__), mode, @city, @name, @rig, @base).strip
  end

  # Give the finished attempt's receipt to the new workflow's first attempt and
  # close that attempt while the handoff still holds it: no session can claim
  # it, and gc runs its gate once the handoff closes.
  def hand_over(attempt, source, meta)
    raise 'the resumed workflow has no first attempt' unless attempt
    return if attempt['status'] == 'closed'
    receipt = read_receipt(source) || raise("the receipt #{source} is gone; restore it and resume")
    receipt = receipt.merge('bead_id' => attempt.fetch('id'), 'attempt' => Integer(attempt.fetch('metadata').fetch('gc.attempt')))
    dir = meta.fetch('bf.receipt_dir')
    Tempfile.create('receipt', dir) do |tmp|
      tmp.write(JSON.generate(receipt))
      tmp.close
      File.rename(tmp.path, File.join(dir, "#{attempt.fetch('id')}.json"))
    end
    command(*@bd, 'update', attempt.fetch('id'), '--status', 'closed', '--force')
  end

  # The unit passed; its gate was cut off before it released the others.
  def finish_unit(row)
    unit = row.fetch('metadata').fetch('bf.unit_id')
    release_dependents(row.fetch('id'), stop: true)
    command(*@bd, 'close', row.fetch('metadata').fetch('bf.success_gate'), '--reason', "Verified unit #{unit}")
    ["release of unit #{unit}", "unit #{unit} had passed and now releases the units that need it"]
  end

  def start_from_needs(row, units)
    unit = row.fetch('metadata').fetch('bf.unit_id')
    # Its workflow starts as soon as the ready marker closes.
    prepare_unit(row, units)
    ["start of unit #{unit}", "unit #{unit} starts from the merged work of the units it needs"]
  end

  def clear_marks(units)
    units.each do |row|
      meta = record(row.fetch('id')).fetch('metadata')
      next unless %w[failed skipped].include?(meta['bf.phase']) || meta['bf.blocked_by']
      command(*@bd, 'update', row.fetch('id'), '--unset-metadata', 'bf.phase', '--unset-metadata', 'bf.blocked_by')
    end
  end
end
