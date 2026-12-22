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

  def locate
    @source = record(@run)
    @meta = @source.fetch('metadata')
    raise 'expected an active feature on this rig' unless @source['issue_type'] == 'convoy' &&
      @source['status'] != 'closed' && @meta['bf.rig'] == @name && %w[full direct].include?(@meta['bf.flow']) && !@meta['bf.abort_requested']
    @subject = record(@id)
    @m = @subject.fetch('metadata')
    @attempt = Integer(@m.fetch('gc.attempt'))
    # gc writes no kind on a step's first attempt and "task" on later ones.
    raise 'expected a completed agent assignment' unless @attempt.positive? && @subject['status'] == 'closed' &&
      ['', 'task'].include?(@m['gc.kind'].to_s)
    raise 'a blocked receipt requires operator resolution' if @m['gc.failure_class'] == 'hard' || @m['gc.outcome'] == 'fail'
    @root = record(@m.fetch('gc.root_bead_id'))
    @control = record(@m.fetch('gc.logical_bead_id'))
    root = @root.fetch('metadata')
    control = @control.fetch('metadata')
    raise 'expected a native exec gate on the same workflow' unless root['gc.kind'] == 'workflow' && control['gc.kind'] == 'ralph' &&
      control['gc.check_mode'] == 'exec' && control['gc.root_bead_id'] == @root['id'] && control['gc.step_id'] == @m['gc.step_id']
    @step = @m.fetch('gc.step_id')
    if root['gc.drain_member_id']
      unit = record(root.fetch('gc.drain_member_id')).fetch('metadata')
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

  def perform
    verify = locate
    output = GateOutput.new(@city, @name, @role, @unit ? '--unit' : @run, verify)
    output.with_attempt do
      locate # Recheck after any already-running verifier releases its lock.
      if @action == 'skip'
        return skip
      end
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
      unless prior
        current!
        evidence = JSON.parse(command(*@bd, 'list', '--id', @id + '-gate', '--all', '--json')).first
        raise 'gate verification already passed' if evidence && evidence.dig('metadata', 'bf.gate_exit').to_s == '0'
        command(*@bd, 'update', @id, '--if-status', 'closed', '--metadata',
          JSON.generate('bf.gate_skip'=>true, 'bf.skip_operator'=>@actor, 'bf.skip_reason'=>@reason))
      end
      @actor, @reason = @m.values_at('bf.skip_operator','bf.skip_reason') if prior
      command(*@bd, 'update', @run, '--set-metadata', "bf.unverified_gate=#{@id}")
      marker = @id + '-skip'
      history = JSON.parse(command(*@bd, 'list', '--id', marker, '--all', '--json'))
      audit('skipped', marker) if history.empty?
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
