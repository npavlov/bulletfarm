# Gas City's trusted exec check. The top-level workflow owns one intake;
# the triage check attaches a lane graph to its still-blocked publication
# iteration. The engine materializes and schedules only the selected lanes.
require 'digest'
require 'tempfile'
require 'json'
require 'open3'

require_relative 'publish'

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
  end

  def gc(*args)
    text, status = Open3.capture2(@gc, '--city', @city, '--rig', @rig, *args)
    raise WitnessInfrastructureError, "gc #{args.first(2).join(' ')} exited #{status.exitstatus}" unless status.success?
    text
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
    raise "blocked: #{record['blocked_reason']}" if record['status'] == 'blocked'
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
    candidates = list('--metadata-field', "gc.root_bead_id=#{root}", '--metadata-field', 'bf.review_phase=publish')
    handoffs = candidates.select { |bead| bead.dig('metadata', 'gc.step_ref').to_s.end_with?('.iteration.1') }
    raise "expected one publication iteration, found #{handoffs.size}" unless handoffs.size == 1
    target = handoffs.first.fetch('id')
    tier = decision.fetch('tier')
    role = {'cheap' => 'reviewer-cheap', 'standard' => 'reviewer', 'strong' => 'reviewer-strong'}.fetch(tier)
    settings = { 'intake_id' => @id, 'reviewer' => "#{@rig}/bulletfarm.#{role}", 'tier' => tier, 'rig' => @rig,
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
    gc('bd', 'update', @id, '--set-metadata', "bf.lane_workflow_id=#{lane_root}",
       '--set-metadata', "bf.triage_digest=#{digest(decision)}",
       '--set-metadata', "bf.review_lanes=#{JSON.generate(decision.fetch('lanes').map { |item| item.fetch('lane') })}")
  end

  def publish
    root = @intake.fetch('bf.lane_workflow_id')
    settled = show(root)
    raise 'selected lane workflow did not pass' unless settled['status'] == 'closed' && settled.dig('metadata', 'gc.outcome') == 'pass'
    decision = plan
    raise 'triage receipt changed after routing' unless digest(decision) == @intake['bf.triage_digest']
    rows = decision.fetch('lanes').map do |item|
      id = item.fetch('lane')
      receipt = lane(id)
      raise "receipt changed after lane check: #{id}" unless digest(receipt) == @intake["bf.lane_digest.#{id}"]
      receipt
    end
    WitnessPublication.new(@city, @rig, @id, @workspace, @intake).run(rows)
  end

  def digest(record)
    Digest::SHA256.hexdigest(JSON.generate(record))
  end

  def run
    case @meta.fetch('bf.review_phase')
    when 'triage' then triage
    when 'lane'
      id = @meta.fetch('bf.lane')
      gc('bd', 'update', @id, '--set-metadata', "bf.lane_digest.#{id}=#{digest(lane(id))}")
    when 'publish' then publish
    else raise 'unexpected review phase'
    end
  end
end

begin
  WitnessCheck.new(ARGV.fetch(0),ARGV.fetch(1),ENV.fetch('GC_BEAD_ID')).run
rescue WitnessInfrastructureError => e
  warn "witness gate: #{e.message}"
  exit 75
rescue StandardError => e
  warn "witness gate: #{e.message}"
  exit 1
end
