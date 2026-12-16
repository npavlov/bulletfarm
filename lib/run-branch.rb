require_relative 'design-flow'

# What an operator can still do with a feature run's branch once the run has
# published its change: bring in its target branch, or run its local build.
# Both need facts no bead holds (the change may have merged, the worktree may
# be gone), so every surface asks here and shows the same reason.
#
#   ruby run-branch.rb local-build CITY RIG_NAME RIG WORKTREE_BASE RUN
#
# exits 0 when the run's local build may start, 1 with the reason on stderr.
module RunBranch
  PROFILE = '.bulletfarm/profile.toml'.freeze
  REVISION = /\A[a-f0-9]{40}(?:[a-f0-9]{24})?\z/.freeze

  def load_run
    @item = record(@run)
    @meta = @item.fetch('metadata', {}) || {}
    raise "expected a feature run on rig #{@name}" unless @item['issue_type'] == 'convoy' && @meta['bf.rig'] == @name &&
      %w[full direct].include?(@meta['bf.flow'])
  end

  def open_run?
    @item['status'] != 'closed'
  end

  # Why a closed run has no change to work on, or nil.
  def unpublished_reason
    return 'the run was aborted' if @meta['bf.abort_requested'].to_s == 'true' || @meta['bf.phase'] == 'aborted'
    return if @meta['bf.phase'] == 'draft' && @meta['bf.pr_number'].to_i.positive? &&
      @meta['bf.pr_url'].to_s.match?(/\Ahttps?:\/\//) && REVISION.match?(@meta['bf.published_head'].to_s)
    'the run finished without publishing a change'
  end

  # The published change as the forge has it. A forge that cannot be read
  # leaves the state unknown, with what it said.
  def change
    @change ||= begin
      forge('bf_forge_get_pr', field('pr_number').to_s)
    rescue StandardError => e
      {'state' => 'unknown', 'error' => e.message.lines.first.to_s.strip}
    end
  end

  def worktree
    path = command('/bin/bash', '-c', '. "$1/worktree.sh"; _bf_worktree_path "$2" "$3" "$4/run"', 'run-worktree',
                   __dir__, @rig, @base, @run).strip
    owned = system('/bin/bash', '-c', '. "$1/worktree.sh"; _bf_worktree_owned "$2" "$3" "$4"', 'run-worktree',
                   __dir__, @rig, path, @branch, out: File::NULL, err: File::NULL)
    owned ? path : nil
  end

  # An unreadable forge does not stop a local build: the worktree is there,
  # and nothing leaves this machine.
  def local_build_reason
    return (worktree ? nil : "the run's worktree does not exist") if open_run?
    return unpublished_reason if unpublished_reason
    return "its change is merged; run the project from #{field('target')} instead" if change['state'] == 'merged'
    "the run's worktree was removed" unless worktree
  end

  def change_reason
    case change['state']
    when 'merged' then 'its change is already merged'
    when 'closed' then 'its change was closed without merging'
    when 'open'
      return if change['head_sha'] == field('published_head') && change['source_branch'] == @branch &&
        change['target_branch'] == field('target')
      'its change has commits or a target this run did not publish'
    else "the state of its change could not be read from the forge: #{change['error']}"
    end
  end

  # The target branch's commit on origin; the last fetched one when origin
  # cannot be reached and STRICT is false, or nil.
  def target_commit(strict: false)
    target = field('target')
    ref = "refs/remotes/origin/#{target}"
    _, err, fetched = Open3.capture3({'GIT_TERMINAL_PROMPT' => '0'}, 'git', '-C', @rig, 'fetch', '--no-tags', '--no-write-fetch-head',
                                     'origin', "+refs/heads/#{target}:#{ref}")
    raise "#{target} could not be fetched from origin: #{err.strip}" if strict && !fetched.success?
    out, status = Open3.capture2e('git', '-C', @rig, 'rev-parse', '-q', '--verify', "#{ref}^{commit}")
    status.success? ? out.strip : nil
  end

  # Commits on the target branch that the published revision lacks.
  def behind(commit)
    out, _, status = Open3.capture3('git', '-C', @rig, 'rev-list', '--count', "#{field('published_head')}..#{commit}")
    status.success? ? out.to_i : nil
  end

  def profile_digest(commit)
    mode, _, blob = command('git', '-C', @rig, 'ls-tree', commit, '--', PROFILE).split("\t").first.to_s.split
    return unless %w[100644 100755].include?(mode)
    Digest::SHA256.hexdigest(command('git', '-C', @rig, 'cat-file', 'blob', blob))
  end

  def approved_profile
    path = File.join(@city, '.gc/bulletfarm/profiles', @name, 'confirmed.sha256')
    File.file?(path) ? File.read(path).strip : nil
  end

  def accepted_profiles
    [approved_profile, @meta['bf.profile_sha256']].compact.reject(&:empty?)
  end

  # Why this target commit cannot be merged, or nil.
  def target_reason(commit)
    target = field('target')
    return "#{target} is not available from origin" unless commit
    return "it already contains the latest #{target}" if behind(commit) == 0
    return if accepted_profiles.include?(profile_digest(commit))
    "#{target} carries a project profile that is not the approved one; commit and push the approved #{PROFILE} to #{target}, then update"
  end

  # What an update does to the profile the run's gates use.
  def profile_change(commit)
    approved = approved_profile
    return 'same' if approved.nil? || approved == profile_digest(field('published_head'))
    commit && profile_digest(commit) == approved ? 'incoming' : 'not_on_target'
  end

  def offer(reason)
    {'available' => reason.nil?, 'reason' => reason}.compact
  end

  # `bulletfarm update RUN --check`: reads only.
  def branch_status
    out = {'runId' => @run, 'target' => field('target'), 'worktree' => !worktree.nil?, 'changeState' => 'unknown',
           'localBuild' => offer(local_build_reason)}
    if open_run?
      return out.merge('update' => offer("the run is open (#{field('phase').tr('_', ' ')}); an update starts from a finished run's published change"))
    end
    return out.merge('update' => offer(unpublished_reason)) if unpublished_reason
    out['changeState'] = change['state'] == 'closed' ? 'closed_unmerged' : change['state']
    blocked = change_reason
    return out.merge('update' => offer(blocked)) if %w[merged closed].include?(change['state'])
    commit = target_commit
    blocked ||= target_reason(commit)
    if blocked.nil? && (tree = worktree) &&
        (command('git', '-C', tree, 'rev-parse', 'HEAD').strip != field('published_head') ||
         !command('git', '-C', tree, 'status', '--porcelain', '--untracked-files=all').empty?)
      blocked = "its worktree #{tree} has changes that were not published; commit them elsewhere or remove them"
    end
    out.merge({'targetCommit' => commit, 'behind' => commit && behind(commit)}.compact,
              'profileChange' => profile_change(commit), 'update' => offer(blocked))
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    action, city, name, rig, base, run = ARGV
    raise 'expected local-build CITY RIG_NAME RIG WORKTREE_BASE RUN' unless action == 'local-build' && run
    flow = DesignFlow.new(city, name, rig, base, run).extend(RunBranch)
    flow.load_run
    reason = flow.local_build_reason
    raise reason if reason
  rescue StandardError => e
    warn "env: #{e.message}"
    exit 1
  end
end
