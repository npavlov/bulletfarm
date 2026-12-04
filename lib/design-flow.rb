require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require_relative 'pipeline-build'
require_relative 'pipeline-plan'

# The run convoy is the authority for planning. A native human gate blocks
# closure of the run while the operator reads the editable design.
class DesignFlow
  include PipelineBuild
  include PipelinePlan
  def initialize(city, name, rig, base, run)
    raise 'invalid run ID' unless run.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    @run, @city, @name, @rig, @base = run, city, name, rig, base
    @gc = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', name]
    @bd = @gc + ['bd']
    @branch = "bulletfarm/run-#{run}"
  end

  def command(*args, input: '')
    out, err, status = Open3.capture3(*args, stdin_data: input)
    raise(err.strip.empty? ? "#{args.first} failed (#{status.exitstatus})" : err.strip) unless status.success?
    out
  end

  def record(id)
    data = JSON.parse(command(*@bd, 'show', id, '--json'))
    data = data.first if data.is_a?(Array)
    raise "missing bead #{id}" unless data && data['id'] == id
    data
  end

  def update(attrs)
    flags = attrs.flat_map { |key, value| ['--set-metadata', "bf.#{key}=#{value}"] }
    command(*@bd, 'update', @run, *flags)
    attrs.each { |key, value| @meta["bf.#{key}"] = value.to_s }
  end

  def field(key)
    @meta.fetch("bf.#{key}") { raise "run has no bf.#{key}" }
  end

  def with_run
    lock_dir = File.join(@city, '.gc/bulletfarm/run-locks', @name)
    FileUtils.mkdir_p(lock_dir)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      @item = record(@run)
      @meta = @item.fetch('metadata')
      raise 'expected an open full-flow run convoy' unless @item['issue_type'] == 'convoy' &&
        @item['status'] != 'closed' && field('flow') == 'full' && field('rig') == @name
      @tree = command('/bin/bash', '-c', '. "$1/worktree.sh"; dir="$(_bf_worktree_path "$2" "$3" "$4/run")" &&
        _bf_worktree_owned "$2" "$dir" "bulletfarm/run-$4" && printf "%s" "$dir"',
        'check-run-worktree', __dir__, @rig, @base, @run).strip
      @spec = File.realpath(File.expand_path(field('spec_dir'), @tree))
      raise 'spec folder escapes the run worktree' unless @spec == @tree || @spec.start_with?(@tree + '/')
      @design = File.join(@spec, 'design.md')
      yield
    end
  end

  def inspect_design
    cap = Integer(field('max_hands'), 10)
    raise 'full-flow crew cap must be between 1 and 20' unless cap.between?(1, 20)
    JSON.parse(command('/bin/bash', File.join(__dir__, 'plan.sh'), 'inspect',
      @city, @name, @tree, @spec, cap.to_s))
  end

  def gate
    # bd records the dependency before returning. Reuse it when recovering
    # from an interruption between gate creation and updating the run.
    title = "Approve design for #{@run}"
    find_gate = lambda do
      deps = record(@run).fetch('dependencies', [])
      deps.find { |d| d['issue_type'] == 'gate' && d['title'] == title && d['status'] != 'closed' }
    end
    found = find_gate.call
    return found.fetch('id') if found
    command(*@bd, 'gate', 'create', '--type', 'human', '--blocks', @run, '--title', title)
    (find_gate.call || raise('human approval gate was not attached')).fetch('id')
  end

  def submit(generation)
    raise 'stale planning assignment' unless generation == field('plan_generation').to_s
    if field('mode') == 'automatic'
      accept_design if field('phase') == 'planning'
      return start_units
    end
    raise 'expected manual mode' unless field('mode') == 'manual'
    raise 'run is not waiting for a design' unless %w[planning awaiting_approval].include?(field('phase'))
    inspect_design
    update('approval_id' => gate, 'phase' => 'awaiting_approval')
    state
  end

  def commit_design(expected_digest)
    bytes = File.binread(@design)
    raise 'design changed during validation; retry' unless Digest::SHA256.hexdigest(bytes) == expected_digest
    git = ['git', '-C', @tree]
    relative = @design.delete_prefix(@tree + '/')
    # Use a private index so an unrelated staged change never enters this
    # commit. Commit the very bytes that passed validation.
    old = command(*git, 'rev-parse', 'HEAD').strip
    blob = command(*git, 'hash-object', '-w', '--stdin', input: bytes).strip
    require 'tmpdir'
    Dir.mktmpdir('bf-design-index') do |dir|
      index = {'GIT_INDEX_FILE' => File.join(dir, 'index')}
      command(index, *git, 'read-tree', old)
      command(index, *git, 'update-index', '--add', '--cacheinfo', '100644', blob, relative)
      tree = command(index, *git, 'write-tree').strip
      if tree != command(*git, 'rev-parse', "#{old}^{tree}").strip
        commit = command(*git, '-c', 'user.name=Bullet Farm', '-c', 'user.email=noreply@users.noreply.github.com',
          'commit-tree', tree, '-p', old, '-m', "Accept design for #{@run}").strip
        command(*git, 'update-ref', "refs/heads/#{@branch}", commit, old)
        old = commit
      end
      command(*git, '--literal-pathspecs', 'reset', '-q', old, '--', relative)
    end
    old
  end

  def accept_design
    design = inspect_design
    revision = commit_design(design.fetch('sha256'))
    update('design_commit' => revision, 'design_sha256' => design.fetch('sha256'), 'phase' => 'approved')
  end

  def approve
    raise 'expected manual mode' unless field('mode') == 'manual'
    return state if field('phase') == 'implementing'
    unless field('phase') == 'approved'
      raise 'run is not awaiting approval' unless field('phase') == 'awaiting_approval'
      accept_design
    end
    gate_id = field('approval_id')
    command(*@bd, 'gate', 'resolve', gate_id) unless record(gate_id)['status'] == 'closed'
    start_units
  end

  def state
    {'run_id' => @run, 'phase' => field('phase'), 'design_path' => @design,
     'convoy_id' => @meta['bf.unit_convoy'], 'workflow_id' => @meta['bf.build_workflow'],
     'plan_generation' => field('plan_generation').to_i, 'plan_workflow' => @meta['bf.plan_workflow'],
     'design_commit' => @meta['bf.design_commit'], 'approval_id' => @meta['bf.approval_id']}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    action, city, name, rig, base, run, detail, artifact = ARGV
    flow = DesignFlow.new(city, name, rig, base, run)
    result = flow.with_run do
      case action
      when 'submit' then flow.submit(detail)
      when 'queue' then flow.queue_architect
      when 'send-back' then flow.send_back(detail)
      when 'verify' then flow.verify_planning(detail, artifact)
      when 'approve' then flow.approve
      else raise 'unknown design action'
      end
    end
    puts JSON.generate(result)
  rescue StandardError => e
    warn "design: #{e.message}"
    exit 1
  end
end
