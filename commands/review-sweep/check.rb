# Gas City's trusted exec check. The top-level workflow owns one intake;
# the triage check attaches a lane graph to its still-blocked final review
# iteration. The engine materializes and schedules only the selected lanes.
require 'digest'
require 'fileutils'
require 'tempfile'
require 'json'
require 'open3'

require_relative 'publish'
require_relative '../../lib/gate-retry'
require_relative '../../agents/review-final/check'

# A valid receipt that says its step cannot be done; its reason is for a person.
class WitnessBlocked < StandardError; end

class WitnessCheck
  PACK = File.expand_path('../..', __dir__)

  def initialize(city, rig, step_id)
    @city, @rig = File.realpath(city), rig
    @gc = ENV.fetch('GC_BIN', 'gc')
    @meta = show(step_id).fetch('metadata')
    @id = @meta.fetch('bf.review_id')
    raise 'invalid review identity' unless /\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z/.match?(@id) && @meta['bf.rig'] == rig
    @workspace = File.join(@city, '.gc', 'bulletfarm', 'reviews', rig, @id)
    raise 'review workspace does not belong to this intake' unless File.realpath(@meta.fetch('bf.workspace')) == @workspace
    @intake = show(@id).fetch('metadata')
    @head = @intake.fetch('bf.head_sha')
    GateRetry.name(run: @id, step: @meta['bf.lane'] || @meta.fetch('bf.review_phase'))
    control = @meta['gc.logical_bead_id'].to_s
    GateRetry.timeout = show(control).fetch('metadata')['gc.check_timeout'] unless control.empty?
  end

  # A check that gc cuts off says nothing, and a lost lane would release the
  # final review. Stop the review first when the time runs out.
  def run
    GateRetry.watch(-> { stop(WitnessInfrastructureError.new('its check ran out of time')) }) { locked }
  end

  def gc(*args)
    # Store commands repeat safely; a cook that may have happened does not.
    return store(*args) if args.first == 'bd'
    text, status = Open3.capture2(@gc, '--city', @city, '--rig', @rig, *args)
    raise WitnessInfrastructureError, "gc #{args.first(2).join(' ')} exited #{status.exitstatus}" unless status.success?
    text
  end

  def store(*args)
    GateRetry.command('store', @gc, '--city', @city, '--rig', @rig, *args)
  rescue GateRetry::CommandFailed => e
    raise WitnessInfrastructureError, "gc #{args.first(2).join(' ')} exited #{e.code}: #{GateRetry.line(e.message)}"
  end

  def show(id)
    record = JSON.parse(gc('bd', 'show', id, '--json'))
    record.is_a?(Array) ? record.fetch(0) : record
  end

  def list(*filters)
    JSON.parse(gc('bd', 'list', '--all', '--include-ephemeral', '--limit', '0', '--json', *filters))
  end

  def checked(file, script, initial, trailing)
    raise "missing regular receipt #{File.basename(file)}" unless File.file?(file) && !File.symlink?(file)
    raw = File.binread(file)
    Tempfile.create('receipt') do |copy|
      copy.write(raw)
      copy.flush
      unless system(RbConfig.ruby, '--disable-gems', File.join(PACK, script), *initial, copy.path, @id, @head, *trailing)
        raise 'invalid review receipt'
      end
    end
    record = JSON.parse(raw)
    raise WitnessBlocked, "blocked: #{record['blocked_reason']}" if record['status'] == 'blocked'
    record
  end

  def plan
    checked(File.join(@workspace, 'triage.json'), 'agents/review-triage/triage.rb', ['check'], [])
  end

  def lane(id)
    checked(File.join(@workspace, 'findings', id + '.json'), 'agents/reviewer/check.rb', [], [id])
  end

  def triage
    decision = plan
    root = @meta.fetch('gc.root_bead_id')
    candidates = list('--metadata-field', "gc.root_bead_id=#{root}", '--metadata-field', 'bf.review_phase=final')
    handoffs = candidates.select { |bead| bead.dig('metadata', 'gc.step_ref').to_s.end_with?('.iteration.1') }
    raise "expected one final-review iteration; start a fresh manual review for an older workflow. Found #{handoffs.size}" unless handoffs.size == 1
    target = handoffs.first.fetch('id')
    tier = decision.fetch('tier')
    role = {'cheap' => 'reviewer-cheap', 'standard' => 'reviewer', 'strong' => 'reviewer-strong'}.fetch(tier)
    security_role = {'cheap' => 'reviewer-security-cheap', 'standard' => 'reviewer-security', 'strong' => 'reviewer-security-strong'}.fetch(tier)
    settings = { 'intake_id' => @id, 'reviewer' => "#{@rig}/bulletfarm.#{role}",
                 'security_reviewer' => "#{@rig}/bulletfarm.#{security_role}", 'tier' => tier, 'rig' => @rig,
                 'review_run' => @meta.fetch('bf.run_id'), 'workspace' => @workspace, 'gate' => File.join(@city, '.gc', 'bulletfarm', 'review-gates', @rig + '.sh') }
    decision.fetch('lanes').each { |row| settings['select_' + row.fetch('lane').tr('-', '_')] = 'true' }
    bindings = settings.flat_map { |key, value| ['--var', "#{key}=#{value}"] }
    roots = list('--metadata-field', 'gc.kind=workflow', '--metadata-field',"gc.var.intake_id=#{@id}")
    raise 'multiple lane workflows for this review' if roots.size > 1
    lane_root = roots.first && roots.first.fetch('id')
    unless lane_root
      result = JSON.parse(gc('formula', 'cook', 'bulletfarm-review-lanes', '--attach', target, *bindings, '--json'))
      raise 'gc did not return a lane graph root' unless result['ok'] && !result['root_id'].to_s.empty?
      lane_root = result.fetch('root_id')
    end
    gc('bd', 'update', @id, '--set-metadata', "bf.lane_workflow_id=#{lane_root}", '--set-metadata', "bf.final_step=#{target}",
       '--set-metadata', "bf.triage_digest=#{digest(decision)}", *covered,
       '--set-metadata', "bf.review_lanes=#{JSON.generate(decision.fetch('lanes').map { |item| item.fetch('lane') })}")
  end

  # What the prepared inputs say this review covers, for the operator. Inputs
  # prepared before scope.json existed say nothing.
  def covered
    path = File.join(@workspace, 'inputs', 'scope.json')
    return [] unless File.file?(path)
    scope = JSON.parse(File.read(path))
    fields = {'bf.review_scope' => scope.fetch('scope')}
    fields['bf.review_scope_reason'] = scope['reason'] if scope['reason']
    fields.flat_map { |key, value| ['--set-metadata', "#{key}=#{value}"] }
  end

  def checked_lanes
    root = @intake.fetch('bf.lane_workflow_id')
    settled = show(root)
    raise 'selected lane workflow did not pass' unless settled['status'] == 'closed' && settled.dig('metadata', 'gc.outcome') == 'pass'
    decision = plan
    raise 'triage receipt changed after routing' unless digest(decision) == @intake['bf.triage_digest']
    decision.fetch('lanes').map do |item|
      id = item.fetch('lane')
      receipt = lane(id)
      raise "receipt changed after lane check: #{id}" unless digest(receipt) == @intake[lane_digest_key(id)]
      receipt
    end
  end

  def final_record
    path = File.join(@workspace, 'final.json')
    unless File.file?(path) && !File.symlink?(path)
      raise 'final review is missing; request a fresh manual review of this change'
    end
    JSON.parse(File.binread(path))
  end

  def verified(record, lanes)
    path = File.join(@workspace, 'discussions.json')
    raise 'missing human discussion snapshot' unless File.file?(path) && !File.symlink?(path)
    threads = JSON.parse(File.binread(path))
    WitnessDecisions.verify(record, @id, @head, lanes, threads, inputs_dir: File.join(@workspace, 'inputs'))
  end

  def verify_final
    record = final_record
    raise WitnessBlocked, "blocked: #{record['blocked_reason']}" if record.is_a?(Hash) && record['status'] == 'blocked'
    approved = verified(record, checked_lanes)
    handoff = WitnessDecisions.handoff(record, approved)
    path = File.join(@workspace, 'handoff.json')
    Tempfile.create('handoff', @workspace) do |tmp|
      tmp.write(JSON.generate(handoff))
      tmp.flush
      File.rename(tmp.path, path)
    end
    gc('bd', 'update', @id, '--set-metadata', "bf.final_digest=#{digest(record)}",
       '--set-metadata', "bf.handoff_digest=#{digest(handoff)}")
  end

  def publish
    record = final_record
    unless @intake['bf.final_digest'] == digest(record)
      raise 'the independent final review has not passed for these inputs; request a fresh manual review'
    end
    lanes = checked_lanes
    approved = verified(record, lanes)
    path = File.join(@workspace, 'handoff.json')
    raise 'verified handoff is missing; request a fresh manual review' unless File.file?(path) && !File.symlink?(path)
    handoff = JSON.parse(File.binread(path))
    expected = WitnessDecisions.handoff(record, approved)
    unless handoff == expected && @intake['bf.handoff_digest'] == digest(handoff)
      raise 'verified handoff changed after final review; request a fresh manual review'
    end
    if @intake.fetch('bf.mode') == 'post'
      current = current_discussions
      snapshot = WitnessDecisions.inputs(lanes, JSON.parse(current), WitnessDecisions.earlier(File.join(@workspace, 'inputs')))
      unless snapshot.fetch('input_digest') == record.fetch('input_digest')
        raise 'human discussions changed after final review; request a fresh review before posting'
      end
    end
    WitnessPublication.new(@city, @rig, @id, @workspace, @intake).
      run(handoff.fetch('findings'), lanes.map { |r| r.fetch('lane') }, WitnessDecisions.follow(record))
  end

  # A read, before anything is posted.
  def current_discussions
    GateRetry.command('forge', '/bin/bash', File.join(__dir__, 'discussions.sh'), @city, @rig, @id, @workspace, '--current')
  rescue GateRetry::CommandFailed => e
    raise WitnessInfrastructureError, "could not refresh human discussions: #{GateRetry.line(e.message)}"
  end

  def digest(record)
    Digest::SHA256.hexdigest(JSON.generate(record))
  end

  def locked
    dir = File.join(@city, '.gc', 'bulletfarm', 'run-locks', @rig)
    FileUtils.mkdir_p(dir, mode: 0700)
    File.open(File.join(dir, @id), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      intake = show(@id)
      raise 'review was aborted' if intake.dig('metadata','bf.abort_requested').to_s == 'true'
      @intake = intake.fetch('metadata')
      begin
        run_phase
      rescue StandardError => e
        stop(e)
        raise
      end
    end
  end

  STEPS = {'triage' => 'Triage', 'final' => 'The final review', 'publish' => 'Publication'}.freeze

  # A review step has one attempt, so a refusal ends the review whatever the
  # exit code. gc skips the rest of this workflow (the formula's abort_scope).
  # The lanes are a workflow of their own, whose end would release the final
  # review: fail that step here, while the lane still blocks it. The reason is
  # recorded first-come: later refusals follow from the first.
  def stop(error)
    step = STEPS.fetch(@meta['bf.review_phase']) { "The #{@meta['bf.lane']} lane" }
    detail = error.message.delete_prefix('blocked: ').split.join(' ')[0, 500]
    reason = "#{step} #{error.is_a?(WitnessBlocked) ? 'is blocked' : 'failed'}: #{detail}"
    gc('bd', 'update', @id, '--set-metadata', "bf.review_failure=#{reason}") if @intake['bf.review_failure'].to_s.empty?
    final = @intake['bf.final_step'].to_s
    return if @meta['bf.review_phase'] != 'lane' || final.empty? || show(final)['status'] == 'closed'
    gc('bd', 'update', final, '--status', 'closed', '--force', '--set-metadata', 'gc.outcome=fail',
       '--set-metadata', 'gc.failure_class=hard', '--set-metadata', "gc.failure_reason=#{reason}")
  rescue StandardError => e
    warn "code review gate: could not record why the review stopped: #{e.message}"
  end

  # bd metadata keys allow only [a-zA-Z0-9_./] after the first character, so
  # a lane named with a hyphen (concurrency-data) is stored with underscores.
  # Lane names never contain underscores, so the mapping cannot collide.
  def lane_digest_key(id)
    "bf.lane_digest.#{id.tr('-', '_')}"
  end

  def run_phase
    case @meta.fetch('bf.review_phase')
    when 'triage' then triage
    when 'lane'
      id = @meta.fetch('bf.lane')
      gc('bd', 'update', @id, '--set-metadata', "#{lane_digest_key(id)}=#{digest(lane(id))}")
    when 'final' then verify_final
    when 'publish' then publish
    else raise 'unexpected review phase'
    end
  end
end

begin
  GateRetry.start(ARGV.fetch(0), ENV.fetch('GC_BEAD_ID'), run: '', step: 'review')
  WitnessCheck.new(ARGV.fetch(0),ARGV.fetch(1),ENV.fetch('GC_BEAD_ID')).run
rescue WitnessInfrastructureError => e
  warn "code review gate: #{e.message}"
  exit 75
rescue StandardError => e
  warn "code review gate: #{e.message}"
  exit 1
ensure
  GateRetry.finish
end
