require_relative '../rework/rework'
require_relative '../../lib/run-branch'
require_relative '../../lib/run-workflow'

# Bring a finished run's branch up to date with its target branch. The merge
# happens in the run's worktree, on top of the published commit. A clean merge
# goes to the publication gate with no agent; a conflict goes to the merge
# step the Integrator (full) or Solo (direct) resolves. Either way only that
# gate pushes, onto the same draft, after every check passed. The recorded
# starting commit stays; each update keeps its own record.
class RunUpdate < Rework
  include RunBranch
  include RunWorkflow

  def update_branch
    lock_dir = File.join(@city, '.gc/bulletfarm/run-locks', @name)
    FileUtils.mkdir_p(lock_dir, mode: 0700)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      load_run
      settle_publication
      return continue_update if open_run?
      reason = unpublished_reason || change_reason
      refuse(reason) if reason
      start_update
    end
  end

  # A change that is ahead of the record because an earlier round's push was
  # never recorded does not stop an update, which repairs the record first.
  # Reads only: the repaired record stays in memory.
  def branch_status
    if !open_run? && unpublished_reason.nil? && change['state'] == 'open' && change['head_sha'] != field('published_head')
      found = begin
        unrecorded_publication
      rescue StandardError
        nil
      end
      if found
        @recorded_head = field('published_head')
        @meta = @meta.merge(publication_attrs(found))
      end
    end
    super
  end

  def refuse(reason)
    raise "run #{@run} cannot be updated: #{reason}"
  end

  # The same request again, after an interruption between reopening the run
  # and handing its merge to the gate.
  def continue_update
    root = @meta['bf.build_workflow'].to_s
    unless field('phase') == 'updating' && !root.empty? && record(root)['status'] != 'closed'
      refuse("it is open (#{field('phase').tr('_', ' ')}); an update starts from a finished run's published change. " \
             'Let it finish, or resume or abort it')
    end
    clean = record(root).fetch('metadata')['gc.formula_name'] == 'bulletfarm-publish'
    release_publication(root, 'Updated from the target branch') if clean
    result(field('update_target'), clean)
  end

  def start_update
    published = field('published_head')
    round = @meta.fetch('bf.update_generation', 0).to_i + 1
    source = "#{@run}-update-#{round}"
    request = rows('--id', source).first
    root = request && attached(source)
    if request && (root || merge_begun?(published, request.fetch('metadata')['bf.update_target']))
      target = request.fetch('metadata').fetch('bf.update_target')
      @tree = worktree or refuse("the run's worktree was removed while it was being updated")
    else
      @tree = prepare_tree(published)
      target = target_commit
      reason = target_reason(target)
      refuse(reason) if reason
      record_request(source, request, round, published, target)
    end
    @spec = File.realpath(File.expand_path(field('spec_dir'), @tree))
    if root
      clean = record(root).fetch('metadata')['gc.formula_name'] == 'bulletfarm-publish'
    else
      clean = merge(published, target)
      root = clean ? cook_publication(source) : cook_merge(source, published, target)
    end
    reopen_run(round, published, target, root, clean)
    release_publication(root, 'Updated from the target branch') if clean
    result(target, clean)
  end

  def merge_begun?(published, target)
    tree = worktree or return false
    git = ['git', '-C', tree]
    merging, _, status = Open3.capture3(*git, 'rev-parse', '-q', '--verify', 'MERGE_HEAD')
    return merging.strip == target if status.success?
    command(*git, 'show', '-s', '--format=%P', 'HEAD').split == [published, target]
  end

  # One durable record per update: what it started from and what it merged.
  # It is also the attach point of the workflow the update cooks.
  def record_request(source, existing, round, published, target)
    attrs = {'bf.kind' => 'update_request', 'bf.run_id' => @run, 'bf.update_base' => published, 'bf.update_target' => target,
             'bf.previous_profile_sha256' => @meta['bf.profile_sha256'].to_s}.merge(RunRound.evidence(@meta))
    if existing
      command(*@bd, 'update', source, '--metadata', JSON.generate(attrs))
    else
      command(*@bd, 'create', "Update #{@run} from #{field('target')}, round #{round}", '--id', source, '--silent',
              '--status', 'open', '--metadata', JSON.generate(attrs))
    end
  end

  # Merge, and take the merge back when no gate could ever accept it: true for
  # a clean merge, false when paths conflict.
  def merge(published, target)
    state = worktree_step('bf_worktree_update', published, target).strip
    refuse("it already contains the latest #{field('target')}") if state == 'current'
    reason = merged_reason
    if reason
      worktree_step('bf_worktree_update_undo', published)
      refuse(reason)
    end
    state == 'merged'
  end

  def worktree_step(name, *args)
    command('/bin/bash', '-c', '. "$1/worktree.sh"; shift; "$@"', 'run-update', File.expand_path('../../lib', __dir__),
            name, @rig, @base, @run, *args)
  end

  def merged_reason
    target = field('target')
    conflicts = command('git', '-C', @tree, 'diff', '--name-only', '--diff-filter=U', '-z').split("\0")
    profile = File.join(@tree, RunBranch::PROFILE)
    return "#{target} changes #{RunBranch::PROFILE} in a way that conflicts with the run's copy" if conflicts.include?(RunBranch::PROFILE)
    @profile = File.file?(profile) && !File.symlink?(profile) && Digest::SHA256.file(profile).hexdigest
    return "merging #{target} leaves a project profile that is not the approved one" unless accepted_profiles.include?(@profile)
    return "#{target} removes the run's spec folder" unless File.directory?(@spec)
    return if field('flow') == 'direct'
    design = File.join(@spec, 'design.md')
    "#{target} changes the run's accepted design" unless File.file?(design) &&
      Digest::SHA256.file(design).hexdigest == field('design_sha256')
  end

  # One write makes the workflow the run's current one. bf.rework_base is the
  # published revision the gate must build on; bf.profile_sha256 becomes the
  # merged profile, which the run keeps even if another is approved later.
  def reopen_run(round, published, target, root, clean)
    attrs = {'bf.phase' => 'updating', 'bf.update_generation' => round, 'bf.update_base' => published, 'bf.update_target' => target,
             'bf.rework_base' => published, 'bf.build_workflow' => root, 'bf.update_rejected_head' => '',
             'bf.verified_head' => clean ? command('git', '-C', @tree, 'rev-parse', 'HEAD').strip : ''}
    attrs[RunRound::NOTE] = nil if @meta.key?(RunRound::NOTE)
    attrs['bf.profile_sha256'] = @profile || Digest::SHA256.file(File.join(@tree, RunBranch::PROFILE)).hexdigest
    command(*@bd, 'update', @run, '--status', 'open', '--metadata', JSON.generate(attrs))
    @meta.merge!(attrs)
  end

  def result(target, clean)
    agent = field('flow') == 'direct' ? 'Solo' : 'the Integrator'
    {'runId' => @run, 'phase' => field('phase'), 'target' => field('target'), 'targetCommit' => target,
     'behind' => behind(target) || 0, 'merge' => clean ? 'clean' : 'conflict', 'spendsTokens' => !clean,
     'summary' => clean ? "#{field('target')} merged cleanly; the publication gate runs the checks and updates the same change, with no agent" :
       "#{field('target')} conflicts with the run; #{agent} resolves the merge, then the gate runs the checks and updates the same change"}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, name, rig, base, json = ARGV.shift(5)
    check = false
    OptionParser.new { |p| p.on('--check') { check = true } }.parse!(ARGV)
    raise OptionParser::InvalidArgument, 'expected one run' unless ARGV.size == 1
    raise OptionParser::InvalidArgument, 'invalid run id' unless ARGV.first.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    flow = RunUpdate.new(city, name, rig, base, ARGV.first)
    if check
      flow.load_run
      out = flow.branch_status
      if json == '1'
        puts JSON.generate(out)
      else
        behind = out['behind']
        puts "Run #{out['runId']}: #{behind ? "#{behind} commit#{'s' unless behind == 1} behind #{out['target']}" : "target #{out['target']}"}"
        puts "Behind: unknown; #{out['behindUnknown']}" if out['behindUnknown']
        if behind.to_i.positive?
          same = out['sameFileCount']
          more = same.to_i - (out['sameFiles'] || []).size
          puts "Same files: #{same.nil? ? 'unknown' : same.zero? ? 'none' : out['sameFiles'].join(', ')}#{" and #{more} more" if more.positive?}"
          puts "Verification: belongs to the older base #{out['verifiedBase'].to_s[0, 12]}, not to #{out['target']} as it is now"
        end
        profile = {'incoming' => 'an update brings in the newly approved project profile',
                   'not_on_target' => "the approved project profile is not on #{out['target']} yet; commit and push it there first"}[out['profileChange']]
        puts "Profile: #{profile}" if profile
        puts "Update: #{out['update']['available'] ? "possible; bulletfarm update #{out['runId']}" : "not possible: #{out['update']['reason']}"}"
        puts "Local build: #{out['localBuild']['available'] ? 'possible' : "not possible: #{out['localBuild']['reason']}"}"
      end
    else
      out = flow.update_branch
      puts(json == '1' ? JSON.generate(out) : "Run #{out['runId']}: #{out['summary']}.")
    end
  rescue OptionParser::ParseError => e
    warn "update: #{e.message}"; exit 2
  rescue StandardError => e
    warn "update: #{e.message}"; exit 1
  end
end
