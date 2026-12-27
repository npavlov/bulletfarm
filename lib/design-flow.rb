require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require_relative 'pipeline-build'
require_relative 'pipeline-plan'
require_relative 'pipeline-direct'
require_relative 'clarify'
require_relative 'gate-retry'

# The forge configuration cannot be used: a person must change a setting.
class ForgeConfigError < StandardError; end
# The forge refused the CLI's credentials (lib/forge.sh exit 4). Callers that
# do not handle it treat it as any other forge error.
class ForgeAuthError < StandardError; end
# The bead store stayed out of reach for as long as a gate may wait for it.
class StoreUnavailable < StandardError; end

# The run convoy is the authority for planning. A native human gate blocks
# closure of the run while the operator reads the editable design.
class DesignFlow
  include PipelineBuild
  include PipelinePlan
  include PipelineDirect
  include PipelineClarify
  def initialize(city, name, rig, base, run)
    raise 'invalid run ID' unless run.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    @run, @city, @name, @rig, @base = run, city, name, rig, base
    @gc = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', name]
    @bd = @gc + ['bd']
    @branch = "bulletfarm/run-#{run}"
  end

  # Store commands a gate may repeat: the same command leaves the same state.
  REPEATABLE = %w[show list update close].freeze

  def command(*args, input: '')
    return store_command(args) if GateRetry.active? && args[0, @bd.size] == @bd && REPEATABLE.include?(args[@bd.size])
    out, err, status = Open3.capture3(*args, stdin_data: input)
    raise(err.strip.empty? ? "#{args.first} failed (#{status.exitstatus})" : err.strip) unless status.success?
    out
  end

  def store_command(args)
    GateRetry.command('store', *args)
  rescue GateRetry::CommandFailed => e
    raise e.message if GateRetry::PERMANENT.fetch('store').match?(e.message)
    raise StoreUnavailable, e.message
  end

  # The forge recorded on the run at dispatch wins; a run without one uses the
  # rig's settings, then its origin remote. Exit 2 from the resolver or from
  # lib/forge.sh means the configuration is unusable, which no retry repairs.
  def forge(*args)
    out, err, status = forge_shell(*args)
    unless status.success?
      message = err.strip.empty? ? "forge #{args.first} failed (#{status.exitstatus})" : err.strip
      raise ForgeConfigError, message if status.exitstatus == 2
      raise ForgeAuthError, message if status.exitstatus == 4
      raise message
    end
    JSON.parse(out)
  end

  # Run a lib/forge.sh function for the run's forge: [stdout, stderr, status].
  # Forge calls carry the forge CLI's credentials (lib/forge-env.sh).
  def forge_shell(*args, env: {})
    target_env = {'BULLETFARM_FORGE' => @meta['bf.forge'], 'BULLETFARM_FORGE_REPO' => @meta['bf.forge_repo'],
                  'BULLETFARM_FORGE_HOST' => @meta['bf.forge_host']}.reject { |_, v| v.to_s.empty? }
    Open3.capture3(target_env.merge(env), '/bin/bash', '-c', '
        . "$1/rig-dir.sh"; . "$1/forge.sh"
        export BULLETFARM_CITY_DIR="$2" BULLETFARM_RIG="$3" BULLETFARM_RIG_DIR="$4"
        bf_resolve_rig "$2" || exit 2
        bf_rig_forge
        problem="$(bf_rig_forge_check)" || { printf "%s\n" "$problem" >&2; exit 2; }
        bf_forge_use "$BF_FORGE_KIND" "$BF_FORGE_REPOSITORY" "$BF_FORGE_HOSTNAME"
        shift 4; "$@"
      ', 'run-forge', __dir__, @city, @name, @rig, *args, stdin_data: '')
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

  def with_run(optional: false, flows: ['full'])
    lock_dir = File.join(@city, '.gc/bulletfarm/run-locks', @name)
    FileUtils.mkdir_p(lock_dir)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      @item = record(@run)
      @meta = @item.fetch('metadata', {}) || {}
      raise 'run is being aborted' if !optional && @meta['bf.abort_requested'].to_s == 'true'
      if optional && @item['issue_type'] == 'convoy' && @item['status'] == 'closed' &&
          @meta['bf.flow'] == 'full' && @meta['bf.rig'] == @name && @meta['bf.design_commit']
        return completed_design
      end
      if optional && (@meta['bf.flow'] != 'full' || @item['status'] == 'closed' || @meta['bf.rig'] != @name)
        return {'run_id' => @run, 'phase' => 'unavailable', 'design_path' => '', 'plan_generation' => 0}
      end
      raise 'expected an open full-flow run convoy' unless @item['issue_type'] == 'convoy' &&
        @item['status'] != 'closed' && flows.include?(field('flow')) && field('rig') == @name
      if optional && field('phase') == 'preparing'
        return {'run_id' => @run, 'phase' => 'preparing', 'design_path' => '',
                'plan_generation' => field('plan_generation').to_i}
      end
      locate_checkout
      yield
    end
  end

  def locate_checkout
    @tree = command('/bin/bash', '-c', '. "$1/worktree.sh"; dir="$(_bf_worktree_path "$2" "$3" "$4/run")" &&
      _bf_worktree_owned "$2" "$dir" "bulletfarm/run-$4" && printf "%s" "$dir"',
      'check-run-worktree', __dir__, @rig, @base, @run).strip
    @spec = File.realpath(File.expand_path(field('spec_dir'), @tree))
    raise 'spec folder escapes the run worktree' unless @spec == @tree || @spec.start_with?(@tree + '/')
    @design = File.join(@spec, 'design.md')
  end

  def crew_policy
    if @meta.key?('bf.crew_policy')
      raise 'unknown crew policy' unless field('crew_policy') == 'specialists'
      return 'specialists'
    end
    cap = Integer(field('max_hands').to_s, 10)
    raise 'full-flow crew cap must be between 1 and 20' unless cap.between?(1, 20)
    cap.to_s
  end

  # The plan in design.md, or in CANDIDATE: a proposed replacement checked
  # against the same rules before it is written.
  def inspect_design(candidate = nil)
    JSON.parse(command('/bin/bash', File.join(__dir__, 'plan.sh'), 'inspect',
      @city, @name, @tree, @spec, crew_policy, @run, *[candidate].compact))
  end

  # One agent makes a small change to a published full run on its run branch
  # (`bulletfarm rework --light`): no Architect, design review or units.
  def light_rework?
    @meta['bf.rework_light'].to_s == 'true'
  end

  # Solo works on the run branch: every direct run, and a light rework.
  def solo_works?
    field('flow') == 'direct' || light_rework?
  end

  # A Tester follows Solo. The Testers of a full run belong to its units.
  def solo_tested?
    field('flow') == 'direct' && field('tester').to_s == 'true'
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
    raise 'run is not waiting for design review' unless %w[planning reviewing].include?(field('phase'))
    queue_design_review
  end

  def commit_design(expected_digest)
    bytes = File.binread(@design)
    raise 'design changed during validation; retry' unless Digest::SHA256.hexdigest(bytes) == expected_digest
    # Commit the very bytes that passed validation.
    commit_file(@design, bytes, "Accept design for #{@run}")
  end

  # Commit BYTES as the file at PATH on the run branch and return the branch's
  # head, which stays when it already has them. A private index keeps an
  # unrelated staged change out of the commit.
  def commit_file(path, bytes, message)
    git = ['git', '-C', @tree]
    relative = path.delete_prefix(@tree + '/')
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
          'commit-tree', tree, '-p', old, '-m', message).strip
        command(*git, 'update-ref', "refs/heads/#{@branch}", commit, old)
        old = commit
      end
      command(*git, '--literal-pathspecs', 'reset', '-q', old, '--', relative)
    end
    old
  end

  def accept_design(expected = nil)
    design = inspect_design
    raise 'the operator corrected what this design starts from; send it back so that it follows the correction' if corrections_pending?
    raise 'design changed since it was read; reload before approving' if expected && design.fetch('sha256') != expected
    raise 'this exact design revision has not passed independent review' unless reviewed?(design.fetch('sha256'))
    revision = commit_design(design.fetch('sha256'))
    update('design_commit' => revision, 'design_sha256' => design.fetch('sha256'), 'phase' => 'approved')
  end

  def approve(expected = nil)
    raise 'expected manual mode' unless field('mode') == 'manual'
    return release_crew if field('phase') == 'implementing'
    unless field('phase') == 'approved'
      raise 'run is not awaiting approval' unless field('phase') == 'awaiting_approval'
      accept_design(expected)
    end
    gate_id = field('approval_id')
    command(*@bd, 'gate', 'resolve', gate_id) unless record(gate_id)['status'] == 'closed'
    start_units
  end

  # Completed worktrees may already be removed. Read the accepted design
  # from its original commit in the rig's shared object store.
  def completed_design
    rev = field('design_commit')
    spec = field('spec_dir')
    raise 'invalid accepted design commit' unless /\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/.match?(rev)
    raise 'invalid accepted design path' if spec.start_with?('/') || spec.split('/').include?('..')
    path = Pathname.new(File.join(spec, 'design.md')).cleanpath.to_s
    content = command('git', '-C', @rig, 'cat-file', 'blob', "#{rev}:#{path}")
    {'run_id' => @run, 'phase' => 'closed', 'design_path' => path, 'content' => content,
     'sha256' => Digest::SHA256.hexdigest(content), 'plan_generation' => field('plan_generation').to_i}
  end

  def read_design
    raise 'design.md must be a file inside the spec folder' if File.symlink?(@design)
    return state unless File.file?(@design)
    content = File.read(@design, encoding: 'UTF-8')
    raise 'design.md must contain UTF-8 text' unless content.valid_encoding?
    state.merge('content' => content, 'sha256' => Digest::SHA256.hexdigest(content))
  end

  def reviewed?(digest)
    @meta['bf.design_reviewed_sha256'] == digest && @meta['bf.review_design_sha256'] == digest
  end

  # Replace design.md with an operator's edit and queue its independent
  # review. The edit is checked first, with every rule the review and approval
  # apply, so a refused save leaves design.md untouched. If the review cannot
  # be queued, the previous revision is put back: a saved revision is always
  # one under review.
  def edit_design(file, digest)
    raise 'run is not awaiting approval' unless field('mode') == 'manual' && field('phase') == 'awaiting_approval'
    raise 'supply the current design SHA-256' unless digest && digest.match?(/\A[0-9a-f]{64}\z/)
    current = read_design
    raise 'design changed since it was read; reload before saving' unless current['sha256'] == digest
    replacement = File.read(file, encoding: 'UTF-8')
    raise 'design.md must contain UTF-8 text' unless replacement.valid_encoding?
    if Digest::SHA256.hexdigest(replacement) == digest
      # Unchanged. A revision that never passed review (left by an earlier
      # failure) gets the review it needs before approval.
      return current if reviewed?(digest)
      queue_design_review
      return read_design
    end
    original = File.binread(@design)
    mode = File.stat(@design).mode & 0777
    require 'tempfile'
    Tempfile.create('.design', @spec) do |tmp|
      tmp.binmode
      tmp.write(replacement)
      tmp.chmod(mode)
      tmp.close
      inspect_design(tmp.path)
      raise 'design changed since it was read; reload before saving' unless read_design['sha256'] == digest
      File.rename(tmp.path, @design)
    end
    begin
      queue_design_review
    rescue StandardError
      restore_design(original, mode)
      raise
    end
    read_design
  end

  def restore_design(bytes, mode)
    Tempfile.create('.design', @spec) do |tmp|
      tmp.binmode
      tmp.write(bytes)
      tmp.chmod(mode)
      tmp.close
      File.rename(tmp.path, @design)
    end
  end

  def state
    {'run_id' => @run, 'phase' => field('phase'), 'design_path' => field('flow') == 'direct' ? '' : @design,
     'convoy_id' => @meta['bf.unit_convoy'], 'workflow_id' => @meta['bf.build_workflow'],
     'plan_generation' => field('plan_generation').to_i, 'plan_workflow' => @meta['bf.plan_workflow'],
     'review_workflow' => @meta['bf.review_workflow'], 'review_design_sha256' => @meta['bf.review_design_sha256'],
     'design_reviewed_sha256' => @meta['bf.design_reviewed_sha256'], 'design_review_verdict' => @meta['bf.design_review_verdict'],
     'design_review_reason' => @meta['bf.design_review_reason'], 'design_review_summary' => @meta['bf.design_review_summary'],
     'design_commit' => @meta['bf.design_commit'], 'approval_id' => @meta['bf.approval_id']}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    action, city, name, rig, base, run, detail, artifact = ARGV
    flow = DesignFlow.new(city, name, rig, base, run)
    if action == 'questions'
      # A read: any feature run, open or finished, without the run lock.
      puts JSON.generate(flow.read_questions_snapshot)
      exit 0
    end
    if action == 'unfollowed'
      # A read for the Architect who is about to finish (lib/receipt.sh).
      text = flow.unfollowed_corrections(detail)
      warn text if text
      exit(text ? 5 : 0)
    end
    # Says why itself for a finished run, which with_run only refuses.
    flow.refuse_finished_correction if action == 'correct'
    flows = %w[verify-clarify answer correct].include?(action) ? %w[full direct] : ['full']
    result = flow.with_run(optional: action == 'read', flows: flows) do
      case action
      when 'submit' then flow.submit(detail)
      when 'read' then flow.read_design
      when 'edit' then flow.edit_design(detail, artifact)
      when 'queue' then flow.queue_architect
      when 'send-back' then flow.send_back(detail)
      when 'verify' then flow.verify_planning(detail, artifact)
      when 'verify-review' then flow.verify_review(detail, artifact)
      when 'approve' then flow.approve(detail)
      when 'verify-clarify' then flow.verify_clarify(detail, artifact)
      when 'answer'
        request = JSON.parse(File.read(detail))
        answers = request.fetch('answers', {})
        raise 'answers must map question ids to text' unless answers.is_a?(Hash) && answers.values.all? { |v| v.is_a?(String) }
        flow.answer(answers, request['defaults'] == true, artifact.to_s.empty? ? 'the operator' : artifact, request.fetch('spec', {}))
      when 'correct'
        flow.correct(JSON.parse(File.read(detail)), artifact.to_s.empty? ? 'the operator' : artifact)
      else raise 'unknown design action'
      end
    end
    puts JSON.generate(result)
  rescue DesignRevisionRequested => e
    warn "design: revision requested: #{e.message}"
    exit 4
  rescue StoreUnavailable => e
    warn "design: #{e.message}"
    exit 75
  rescue StandardError => e
    warn "design: #{e.message}"
    exit 1
  end
end
