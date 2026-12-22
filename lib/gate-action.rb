require 'etc'
require 'optparse'
require_relative 'design-flow'
require_relative 'gate-output'

# Operate on one immutable iteration, never on the next attempt that might
# already be pending under the same logical step.
class GateAction < DesignFlow
  def initialize(city, name, rig, base, run, id, action, actor, reason)
    super(city, name, rig, base, run)
    raise 'invalid iteration ID' unless /\A[A-Za-z0-9][A-Za-z0-9._-]{0,180}\z/.match?(id)
    raise 'expected an operator name' unless actor && !actor.strip.empty? && actor.bytesize <= 128 && !actor.match?(/[[:cntrl:]]/)
    raise 'skipping requires a reason of up to 2048 bytes' if action == 'skip' && (reason.to_s.strip.empty? || reason.bytesize > 2048)
    @id, @action, @actor, @reason = id, action, actor, reason
    ENV['GC_BEAD_ID'] = id
  end

  # The beads of IDS in one read, by id.
  def records(*ids)
    ids = ids.uniq
    rows = JSON.parse(command(*@bd, 'show', *ids, '--json'))
    rows = (rows.is_a?(Array) ? rows : [rows]).to_h { |row| [row['id'], row] }
    ids.each { |id| raise "missing bead #{id}" unless rows[id] }
    rows
  end

  # The run, the attempt, its workflow and control, and a unit's assignment.
  # Only the beads themselves name the last three, so the first call reads up to
  # three times; they never change, so each later call is one read of all.
  def read
    beads = records(@run, @id, *@related)
    meta = beads[@id].fetch('metadata')
    @related = meta.values_at('gc.root_bead_id', 'gc.logical_bead_id').reject { |id| id.to_s.empty? }
    missing = @related - beads.keys
    beads.merge!(records(*missing)) unless missing.empty?
    member = beads[meta['gc.root_bead_id']]&.dig('metadata', 'gc.drain_member_id')
    if member
      @related << member
      beads.merge!(records(member)) unless beads.key?(member)
    end
    @beads = beads
  end

  def locate
    read
    @source = @beads.fetch(@run)
    @meta = @source.fetch('metadata')
    raise 'expected an active feature on this rig' unless @source['issue_type'] == 'convoy' &&
      @source['status'] != 'closed' && @meta['bf.rig'] == @name && %w[full direct].include?(@meta['bf.flow']) && !@meta['bf.abort_requested']
    @subject = @beads.fetch(@id)
    @m = @subject.fetch('metadata')
    @attempt = Integer(@m.fetch('gc.attempt'))
    # gc writes no kind on a step's first attempt and "task" on later ones.
    raise 'expected a completed agent assignment' unless @attempt.positive? && @subject['status'] == 'closed' &&
      ['', 'task'].include?(@m['gc.kind'].to_s)
    raise 'a blocked receipt requires operator resolution' if @m['gc.failure_class'] == 'hard' || @m['gc.outcome'] == 'fail'
    @root = @beads.fetch(@m.fetch('gc.root_bead_id'))
    @control = @beads.fetch(@m.fetch('gc.logical_bead_id'))
    root = @root.fetch('metadata')
    control = @control.fetch('metadata')
    raise 'expected a native exec gate on the same workflow' unless root['gc.kind'] == 'workflow' && control['gc.kind'] == 'ralph' &&
      control['gc.check_mode'] == 'exec' && control['gc.root_bead_id'] == @root['id'] && control['gc.step_id'] == @m['gc.step_id']
    @step = @m.fetch('gc.step_id')
    if root['gc.drain_member_id']
      unit = @beads.fetch(root.fetch('gc.drain_member_id')).fetch('metadata')
      raise 'unit belongs to another run' unless unit['bf.run_id'] == @run && %w[bulletfarm-unit bulletfarm-unit-tested bulletfarm-unit-resume].include?(root['gc.formula_name'])
      @unit = unit.fetch('bf.unit_id')
      @role = {'implement'=>'implementer','test'=>'tester'}.fetch(@step)
      return ['/bin/bash', File.join(__dir__, 'unit-gate.sh'), "verify-#{@role}", @city, @name, @rig, @base]
    end
    raise 'gate belongs to another run' unless root['gc.var.run_id'] == @run && root['gc.formula_name'].to_s.start_with?('bulletfarm-')
    if @root['id'] == @meta['bf.plan_workflow']
      @role = 'architect'
      return ['/bin/bash', File.join(__dir__, 'design-gate.sh'), 'verify', @city, @name, @rig, @base, @run, @meta.fetch('bf.plan_generation').to_s]
    end
    if @root['id'] == @meta['bf.review_workflow']
      @role = 'design-reviewer'
      return ['/bin/bash', File.join(__dir__, 'review-gate.sh'), 'verify', @city, @name, @rig, @base, @run, @meta.fetch('bf.review_assignment')]
    end
    raise 'not the current build workflow' unless @root['id'] == @meta['bf.build_workflow']
    @role = @m.fetch('bf.role')
    raise 'expected a known pipeline role' unless %w[solo tester integrator publisher resolver].include?(@role)
    # Skipping publication would finish the run without a draft.
    raise 'the publication gate cannot be skipped; retry it or abort the run' if %w[publisher resolver].include?(@role) && @action == 'skip'
    ['/bin/bash', File.join(__dir__, 'final-gate.sh'), 'verify', @city, @name, @rig, @base, @run, @role]
  end

  def current!
    raise 'the workflow or gate already finished' if @root['status'] == 'closed' || @control['status'] == 'closed'
    deps = @control.fetch('dependencies', [])
    current = deps.select { |d| d['dependency_type'] == 'blocks' && d.dig('metadata','gc.logical_bead_id') == @control['id'] }
    latest = current.max_by { |d| d.dig('metadata','gc.attempt').to_i }
    raise 'this attempt was superseded' unless latest && latest['id'] == @id
    path = File.join(@city, '.gc', 'bulletfarm', 'receipts', @run, @id + '.json')
    if File.exist?(path) || File.symlink?(path)
      raise 'expected a regular receipt of up to 64 KiB' unless File.file?(path) && !File.symlink?(path) && File.size(path) <= 65_536
      receipt = JSON.parse(File.binread(path))
      raise 'a blocked receipt requires operator resolution' if receipt['status'] == 'blocked'
    end
  end

  def audit(outcome, id = nil)
    attrs = {'bf.kind'=>'gate_action', 'bf.run_id'=>@run, 'bf.gate_root'=>@root.fetch('id'), 'bf.gate_step'=>@step,
      'bf.gate_attempt'=>@attempt, 'bf.gate_control'=>@id, 'bf.gate_unit'=>@unit.to_s, 'bf.operator'=>@actor,
      'bf.operator_action'=>@action, 'bf.operator_reason'=>@reason.to_s, 'bf.operator_outcome'=>outcome}
    command(*@bd, 'create', "#{@action.capitalize} #{@step} attempt #{@attempt}", '--silent', '--status', 'closed',
      '--metadata', JSON.generate(attrs), *(id ? ['--id', id] : []))
  end

  def response(outcome)
    {'runId'=>@run, 'gateId'=>@id, 'attempt'=>@attempt, 'action'=>@action, 'outcome'=>outcome, 'operator'=>@actor, 'reason'=>@reason.to_s}
  end

  # VERIFY, run where gc runs the check of this step: in gc's environment for it,
  # after what the installed gate script sets (lib/gate-env.sh), and without this
  # terminal. The operator's shell, the panel's service and an MCP client all
  # start this verb, each with an environment of its own; none reaches the gate.
  def as_gc_runs(verify)
    control = @control.fetch('metadata')
    script = control['gc.check_path'].to_s
    raise "the installed gate script is missing: #{script.empty? ? 'the step names none' : script}" unless File.file?(script)
    # gc's own order: the control's directory, else its workflow's.
    work = [control, @root.fetch('metadata')].flat_map { |meta| meta.values_at('work_dir', 'gc.work_dir') }
    work = work.find { |dir| !dir.to_s.empty? }
    ENV['GC_ITERATION'] = @attempt.to_s
    ENV['BF_GATE_ROOT'] = @root.fetch('id')
    ['/bin/bash', '-c', '. "$1"; shift; bf_gate_rerun "$@"', 'gate-env', File.join(__dir__, 'gate-env.sh'),
     @city, @rig, work ? File.expand_path(work, @rig) : '', script, *verify]
  end

  def perform
    verify = locate
    verify = as_gc_runs(verify) if @action == 'retry'
    output = GateOutput.new(@city, @name, @role, @unit ? '--unit' : @run, verify, beads: @beads, detach: true)
    output.with_attempt do
      return skip if @action == 'skip' # It reads them again under the run's lock.
      locate # Recheck after any already-running verifier releases its lock.
      current!
      raise 'gate was skipped' if @m['bf.gate_skip']
      # Run the trusted pack entry point on this exact subject. The native
      # scheduler alone advances attempts. A failed operator rerun cannot
      # dispatch an additional worker.
      times = GateRetry.times(@city, @id)
      GateRetry.mark('start', times)
      begin
        status = output.run_locked(forward: false)
      ensure
        GateRetry.mark('end', times)
      end
      outcome = status == 0 ? 'pass' : status == 75 ? 'error' : 'fail'
      audit(outcome)
      response(outcome)
    end
  end

  def skip
    lock_dir = File.join(@city, '.gc', 'bulletfarm', 'run-locks', @name)
    FileUtils.mkdir_p(lock_dir, mode: 0700)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      locate
      prior = @m['bf.gate_skip']
      marker = @id + '-skip'
      recorded = JSON.parse(command(*@bd, 'list', '--id', "#{@id}-gate,#{marker}", '--all', '--json'))
      unless prior
        current!
        evidence = recorded.find { |row| row['id'] == @id + '-gate' }
        raise 'gate verification already passed' if evidence && evidence.dig('metadata', 'bf.gate_exit').to_s == '0'
        command(*@bd, 'update', @id, '--if-status', 'closed', '--metadata',
          JSON.generate('bf.gate_skip'=>true, 'bf.skip_operator'=>@actor, 'bf.skip_reason'=>@reason))
      end
      @actor, @reason = @m.values_at('bf.skip_operator','bf.skip_reason') if prior
      command(*@bd, 'update', @run, '--set-metadata', "bf.unverified_gate=#{@id}")
      audit('skipped', marker) unless recorded.any? { |row| row['id'] == marker }
      if @control['status'] != 'closed'
        command(*@bd, 'update', @control.fetch('id'), '--if-status', @control.fetch('status'), '--status', 'closed',
          '--set-metadata', 'gc.terminal=true', '--set-metadata', 'gc.outcome=skipped')
      elsif @control.dig('metadata','gc.outcome') != 'skipped'
        raise 'the gate closed with a different verdict'
      end
      response('skipped')
    end
  end

end

begin
  action, city, name, rig, base, json, run, iteration, *flags = ARGV
  actor = Etc.getpwuid.name
  reason = nil
  OptionParser.new do |parser|
    parser.on('--operator NAME') { |name_arg| actor = name_arg }
    parser.on('--reason TEXT') { |text| reason = text } if action == 'skip'
  end.parse!(flags)
  raise OptionParser::InvalidArgument, 'expected RUN and ITERATION' unless run && iteration && flags.empty?
  result = GateAction.new(city, name, rig, base, run, iteration, action, actor, reason).perform
  puts(json == '1' ? JSON.generate(result) : "#{action.capitalize} #{iteration} attempt #{result['attempt']}: #{result['outcome']} (#{result['operator']})")
rescue OptionParser::ParseError => e
  warn "gate action: #{e.message}"
  exit 2
rescue StandardError => e
  warn "gate action: #{e.message}"
  exit 1
end
