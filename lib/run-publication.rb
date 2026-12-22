require_relative 'run-round'

# What a run published when its record does not say so.
#
# The publication gate names the revision on the run (bf.publishing_head)
# before it pushes it, opens or refreshes the change, records the publication
# and closes the run. A gate that dies on the way leaves a published run whose
# record is behind. Abort, rework and update repair that record here, under the
# run's lock. Origin and the forge say what was published. It counts only when
# it is a commit this run made: a person may push to the branch too.
#
# Mixed into DesignFlow; @meta is the run's metadata.
module RunPublication
  REVISION = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/.freeze

  # The publication the run's record names, or nil.
  def recorded_publication
    head, number, url = @meta.values_at('bf.published_head', 'bf.pr_number', 'bf.pr_url').map(&:to_s)
    {'head' => head, 'number' => number.to_i, 'url' => url} if REVISION.match?(head) && number.to_i.positive? && !url.empty?
  end

  # The publication origin and the forge hold beyond the run's record, or nil.
  # Raises when either cannot be read.
  def unrecorded_publication
    tip = origin_tip
    return if tip.nil? || tip == @meta['bf.published_head'] || !made_by_run?(tip)
    number = @meta['bf.pr_number'].to_i
    change = number.positive? ? forge('bf_forge_get_pr', number.to_s) : forge('bf_forge_find_change', @branch)
    return unless change && change['head_sha'] == tip && change['source_branch'] == @branch &&
      change['number'].to_i.positive? && change['url'].to_s.match?(%r{\Ahttps?://})
    # As the push that was cut off would have left it.
    command('git', '-C', @rig, 'update-ref', "refs/remotes/origin/#{@branch}", tip)
    {'head' => tip, 'number' => change.fetch('number'), 'url' => change.fetch('url')}
  end

  # The run branch on origin, nil when it is not there.
  def origin_tip
    out, err, status = Open3.capture3({'GIT_TERMINAL_PROMPT' => '0'}, 'git', '-C', @rig, 'ls-remote', '--exit-code', 'origin', "refs/heads/#{@branch}")
    return if status.exitstatus == 2
    raise "origin could not be read: #{err.strip.gsub(%r{://[^/@\s]*@}, '://').gsub(/\s*\n\s*/, ' ')}" unless status.success?
    out.split.first
  end

  # A commit in the run's own history that builds on what it published before
  # and that its gate was about to push. An older pack did not name that one:
  # then its last verified revision or a receipt of the run has to.
  def made_by_run?(sha)
    return false unless REVISION.match?(sha) && system('git', '-C', @rig, 'cat-file', '-e', "#{sha}^{commit}", err: File::NULL)
    before = [@meta['bf.published_head'], @meta['bf.start_commit']].find { |commit| REVISION.match?(commit.to_s) }
    return false if before && (before == sha || !ancestor?(before, sha))
    pushing = @meta[RunRound::PUSHING].to_s
    REVISION.match?(pushing) && ancestor?(sha, pushing) || sha == @meta['bf.verified_head'] || named_in_receipt?(sha)
  end

  # The run's checkout holds exactly SHA, with nothing uncommitted.
  def checkout_at?(sha)
    command('git', '-C', @tree, 'rev-parse', 'HEAD').strip == sha &&
      command('git', '-C', @tree, 'status', '--porcelain', '--untracked-files=all').empty?
  end

  def ancestor?(older, newer)
    system('git', '-C', @rig, 'merge-base', '--is-ancestor', older, newer, err: File::NULL)
  end

  def named_in_receipt?(sha)
    Dir.glob(File.join(@city, '.gc/bulletfarm/receipts', @run, '*.json')).any? do |path|
      receipt = JSON.parse(File.read(path))
      next unless receipt.is_a?(Hash) && receipt['run_id'] == @run
      commits = receipt['commits'].is_a?(Array) ? receipt['commits'].grep(Hash).map { |commit| commit['sha'] } : []
      [receipt['head_sha'], *commits].include?(sha)
    rescue JSON::ParserError, SystemCallError
      false
    end
  end

  # What the publication gate would have written for FOUND, for --metadata.
  def publication_attrs(found)
    head = found.fetch('head')
    attrs = {'bf.phase' => 'draft', 'bf.published_head' => head, 'bf.verified_head' => head, 'bf.pr_url' => found.fetch('url'),
             'bf.pr_number' => found.fetch('number').to_s}
    [RunRound::PUSHING, 'bf.abort_requested', 'bf.abort_finished', 'bf.blocked_unit', 'bf.blocked_reason', 'gc.outcome'].each { |key| attrs[key] = nil }
    # The verification belongs to one revision.
    attrs['bf.verification'] = nil unless RunRound.verified_head(@meta['bf.verification']) == head
    attrs.merge(published_design(head))
  end

  # The accepted design is the one in the published revision.
  def published_design(head)
    return {} unless @meta['bf.flow'] == 'full'
    path = Pathname.new(File.join(field('spec_dir'), 'design.md')).cleanpath.to_s
    design, _, status = Open3.capture3('git', '-C', @rig, 'cat-file', 'blob', "#{head}:#{path}")
    digest = Digest::SHA256.hexdigest(design)
    return {} if !status.success? || digest == @meta['bf.design_sha256']
    {'bf.design_sha256' => digest, 'bf.design_commit' => head}
  end

  # Before a finished run starts another round. @item is the run's bead.
  def settle_publication
    return unless @meta['bf.phase'] == 'draft'
    @item['status'] == 'closed' ? repair_publication : close_published
    nil
  end

  # The gate recorded the publication and was cut off before it closed the run.
  def close_published
    return unless recorded_publication
    root = @meta['bf.build_workflow'].to_s
    unless root.empty? || record(root)['status'] == 'closed'
      raise 'the change is published and Gas City is still finishing this run; try again once the run is finished'
    end
    command(*@bd, 'close', @run, '--reason', "Draft #{field('pr_url')}")
    @item['status'] = 'closed'
  end

  # A round pushed its revision, and was aborted before that was recorded.
  def repair_publication
    found = begin
      unrecorded_publication
    rescue StandardError
      nil # What needs origin or the forge next says why it cannot be read.
    end
    return unless found
    advance_checkout(field('published_head'), found.fetch('head'))
    attrs = publication_attrs(found)
    command(*@bd, 'update', @run, '--metadata', JSON.generate(attrs))
    @meta.merge!(attrs)
  end

  # The run branch and its checkout follow the record. A checkout that is not
  # at the recorded revision is left alone: the round that starts next refuses
  # it, or finds it where it has to be.
  def advance_checkout(from, to)
    command('/bin/bash', '-c', '
      . "$1/worktree.sh"; branch="bulletfarm/run-$4"; tree="$(_bf_worktree_path "$2" "$3" "$4/run")" || exit 1
      [ "$(git -C "$2" rev-parse -q --verify "refs/heads/$branch")" = "$5" ] || exit 0
      if _bf_worktree_owned "$2" "$tree" "$branch"; then
        git -C "$tree" -c core.hooksPath=/dev/null merge -q --ff-only "$6" >&2
      elif [ ! -e "$tree" ]; then
        git -C "$2" update-ref "refs/heads/$branch" "$6" "$5"
      fi
    ', 'advance-checkout', __dir__, @rig, @base, @run, from, to)
  end
end
