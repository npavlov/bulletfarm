require 'set'
require 'time'
require_relative '../../lib/design-flow'
require_relative '../../lib/run-round'
require_relative '../../lib/run-publication'
require_relative '../env/preview'

class RunAbort < DesignFlow
  include RunPublication

  ID = /\A[a-z0-9][a-z0-9-]*\z/
  ROOT_BINDINGS = %w[gc.var.run_id gc.var.qa_run gc.var.review_bead gc.var.intake_id].freeze

  def rows
    JSON.parse(command(*@bd, 'list', '--all', '--include-ephemeral', '--include-gates', '--limit', '0', '--json'))
  end

  def fields(row)
    row.fetch('metadata', {}) || {}
  end

  def identify(requested)
    source = record(requested)
    m = fields(source)
    if m['gc.kind'] == 'workflow' && %w[bulletfarm-review bulletfarm-review-lanes].include?(m['gc.formula_name'])
      @run = m['gc.var.review_bead'] || m.fetch('gc.var.intake_id')
      source = record(@run)
    elsif source['issue_type'] == 'convoy' && m['gc.synthetic'].to_s == 'true'
      roots = rows.select { |r| fields(r)['gc.formula_name'] == 'bulletfarm-review' && fields(r)['gc.input_convoy_id'] == requested }
      raise 'expected one Code Review workflow for this convoy' unless roots.size == 1
      @run = fields(roots.first).fetch('gc.var.review_bead')
      source = record(@run)
    end
    raise 'invalid source ID' unless ID.match?(@run)
    m = fields(source)
    if source['issue_type'] == 'convoy' && m['bf.rig'] == @name
      return ['pipeline', @run] if %w[full direct].include?(m['bf.flow'])
      return ['qa', m['bf.qa_source']] if ID.match?(m['bf.qa_source'].to_s) && m['bf.qa_head']
    elsif m['bf.review_watch'] && m['bf.order_name'] && m['bf.change_number'] && m['bf.head_sha']
      return ['witness', @run]
    end
    raise 'expected a Bullet Farm feature, Code Review review or Manual QA run on this rig'
  end

  # Follow only the pack's run identity and gc's native membership/source
  # relations. A QA source points to its finished feature in the opposite direction.
  def members(all, source)
    ids = Set[@run]
    m = fields(source)
    if @track == 'pipeline'
      source.fetch('dependencies', []).each do |dep|
        ids << dep['id'] if dep['issue_type'] == 'gate' && dep['title'] == "Approve design for #{@run}"
      end
      # A crash can leave the unit convoy created but its workflow unattached.
      # Validate the actual tracked assignments before accepting a candidate.
      assignments = all.select { |row| fields(row)['bf.run_id'] == @run && fields(row)['bf.unit_id'] }.map { |row| row['id'] }.to_set
      name = Regexp.escape(@run)
      unit_title = /\AUnits for #{name}(?:, rework \d+)?\z/
      crew_title = /\ACrew for #{name}(?:-rw-\d+)?: (?:backend|frontend|fullstack|security), (?:tested|untested), \d+\z/
      all.each do |convoy|
        next unless convoy['issue_type'] == 'convoy'
        title = convoy['title'].to_s
        next unless unit_title.match?(title) || crew_title.match?(title)
        tracked = record(convoy['id']).fetch('dependencies', []).select { |d| d['dependency_type'] == 'tracks' }
        ids << convoy['id'] if !tracked.empty? && tracked.all? { |dep| assignments.include?(dep['id']) }
      end
    end
    all.each do |row|
      meta = fields(row)
      ids << row['id'] if meta['bf.run_id'] == @run || meta['bf.budget_run'] == @run ||
        (meta['gc.kind'] == 'workflow' && meta['gc.formula_name'].to_s.start_with?('bulletfarm-') && ROOT_BINDINGS.any? { |k| meta[k] == @run })
    end
    loop do
      before = ids.size
      all.each do |row|
        meta = fields(row)
        if meta['gc.kind'] == 'workflow' && meta['gc.formula_name'].to_s.start_with?('bulletfarm-') && (ids.include?(meta['gc.drain_member_id']) || ids.include?(meta['gc.input_convoy_id']))
          ids << row['id']
        end
        ids << row['id'] if ids.include?(meta['gc.root_bead_id'])
        if meta['gc.kind'] == 'workflow' && ids.include?(row['id'])
          parent = meta['gc.input_convoy_id']
          input = all.find { |r| r['id'] == parent }
          if input && input['issue_type'] == 'convoy' && (fields(input)['gc.synthetic'].to_s == 'true' || parent == m['bf.unit_convoy'])
            ids << parent
          end
        end
      end
      break if ids.size == before
    end
    all.select { |r| ids.include?(r['id']) }
  end

  def session_id(row)
    meta = fields(row)
    meta['gc.session_id'] || meta['session_id'] || meta['gc.sessionId'] || row['assignee']
  end

  def stop_sessions(all, owned)
    owned_ids = owned.map { |r| r.fetch('id') }.to_set
    sessions = all.select { |r| r['status'] == 'in_progress' && owned_ids.include?(r['id']) }.map { |r| session_id(r) }.compact.uniq
    return if sessions.empty?
    directory = JSON.parse(command(*@gc, 'session', 'list', '--state', 'all', '--json')).fetch('sessions')
    sessions.each do |id|
      # Pool slot names can be reused. Only an exact durable session ID can
      # authorize a stop, including the legacy direct-assignment form.
      session = directory.find { |candidate| candidate['id'] == id }
      next unless session && session['rig'] == @name && !session['closed'] && session['state'] == 'active'
      next unless File.basename(session.fetch('template', '')).start_with?('bulletfarm.')
      claims = rows.select { |r| r['status'] == 'in_progress' && session_id(r) == id }
      next unless claims.any? { |r| owned_ids.include?(r['id']) }
      if claims.any? { |r| !owned_ids.include?(r['id']) }
        raise "session #{id} also holds work on another run; retained its runtime and worktrees"
      end
      command(*@gc, 'session', 'suspend', id, '--json')
      @stopped << id
    end
  end

  def close_bead(row, extra = [])
    command(*@bd, 'update', row.fetch('id'), '--status', 'closed', '--force',
      '--if-status', row.fetch('status'), '--set-metadata', 'gc.outcome=canceled', *extra)
  rescue StandardError
    raise unless record(row.fetch('id'))['status'] == 'closed'
  end

  def cancel_graph(source)
    4.times do
      all = rows
      active = members(all, source).reject { |r| r['status'] == 'closed' || r['id'] == @run }
      return if active.empty?
      # gc checks cancellation on each workflow root before dispatching work.
      active.select { |r| fields(r)['gc.kind'] == 'workflow' }.each do |root|
        command(*@bd, 'update', root['id'], '--set-metadata', 'gc.cancel_requested=true')
      end
      stop_sessions(all, active)
      active.sort_by { |r| fields(r)['gc.kind'] == 'workflow' ? 0 : 1 }.each { |row| close_bead(row) }
    end
    raise 'run graph changed during cancellation; retry abort to finish'
  end

  # What cleanup had to leave: checkouts with unsaved work, and the branches
  # of checkouts that were already gone, as after a lost city.
  def clean_worktrees
    return [[], [], []] if @track == 'witness' # Its immutable review inputs and receipts are city history.
    units, path, prefix = checkouts
    retained = []
    reasons = []
    kept = []
    (units + [path]).each do |tree|
      args = [WORKTREES, @rig, @base, @run]
      args << File.basename(tree) if tree != path
      out, result = Open3.capture2e('/bin/bash', '-c', '. "$1"; shift; bf_worktree_remove "$@"', 'abort-clean', *args)
      next if result.success?
      warn out.strip
      if result.exitstatus == 3
        kept << (tree == path ? "bulletfarm/run-#{@run}" : prefix + File.basename(tree))
      else
        retained << tree
        reasons << reason(out)
      end
    end
    [retained, kept, reasons]
  end

  WORKTREES = File.expand_path('../../lib/worktree.sh', __dir__)

  # The helper's own words, without what git printed before them.
  def reason(out)
    said = out.lines.map(&:strip).reject(&:empty?)
    (said.reverse.find { |line| line.include?('worktree: ') } || said.last).to_s.sub(/\A.*?worktree: /, '')
  end

  # The run's unit checkouts, including those of branches whose checkout is
  # gone, its own checkout, and the prefix of its unit branches.
  def checkouts
    path = command('/bin/bash', '-c', '. "$1"; _bf_worktree_path "$2" "$3" "$4/run"', 'abort-path', WORKTREES, @rig, @base, @run).strip
    unit_dir = File.join(File.dirname(path), 'units')
    prefix = "bulletfarm/unit-#{@run}/"
    branches = command('git', '-C', @rig, 'for-each-ref', '--format=%(refname:short)', "refs/heads/#{prefix}").lines.map(&:strip)
    units = Dir.glob(File.join(unit_dir, '*'))
    branches.each do |branch|
      unit = branch.delete_prefix(prefix)
      units << File.join(unit_dir, unit) if ID.match?(unit)
    end
    [units.uniq, path, prefix]
  end

  # The checkouts of a published run stay until its change is merged. The work
  # of its aborted round moves to branches of its own, and each checkout goes
  # back to the published revision, where another round can start.
  def set_back_worktrees(published, label)
    units, path, = checkouts
    saved = []
    retained = []
    reasons = []
    (units + [path]).each do |tree|
      unit = File.basename(tree) if tree != path
      save = "bulletfarm/aborted/#{@run}/#{label}/#{unit ? "unit-#{unit}" : 'run'}"
      out, err, result = Open3.capture3('/bin/bash', '-c', '. "$1"; shift; bf_worktree_set_back "$@"', 'abort-set-back',
                                        WORKTREES, @rig, @base, @run, published, save, *[unit].compact)
      saved.concat(out.lines.map(&:strip).reject(&:empty?))
      next if result.success?
      warn err.strip
      retained << tree
      reasons << reason(err)
    end
    [saved, retained, reasons]
  end

  # End ROUND: the run is finished again as it was before, in one write.
  def return_to_published(source, meta, round)
    records = rows.select { |row| row['id'].to_s.start_with?("#{@run}-rework-", "#{@run}-update-") }.to_h { |row| [row['id'], fields(row)] }
    command(*@bd, 'update', @run, '--status', 'closed', '--force', '--if-status', source.fetch('status'),
            '--metadata', JSON.generate(RunRound.restored(@run, meta, round, records)))
    final = record(@run)
    raise 'run changed while closing; retry abort to finish' unless final['status'] == 'closed' && fields(final)['bf.phase'] == 'draft'
  end

  # Match the sweep's directory/file lock order. An order can be renamed
  # by an editor, or removed while an existing intake is still active.
  def with_order(name)
    return yield unless @track == 'witness'
    raise 'invalid review order name' unless /\Areview-[a-z0-9][a-z0-9-]*\z/.match?(name.to_s)
    dir = ENV.fetch('ORDER_DIR', File.join(@city, 'orders'))
    return yield unless File.directory?(dir)
    File.open(dir) do |directory|
      directory.flock(File::LOCK_SH)
      path = File.join(dir, name + '.toml')
      return yield unless File.file?(path)
      File.open(path) do |order|
        order.flock(File::LOCK_EX)
        yield
      end
    end
  end

  def abort
    @track, lock_id = identify(@run)
    dir = File.join(@city, '.gc', 'bulletfarm', @track == 'qa' ? 'qa-locks' : 'run-locks', @name)
    FileUtils.mkdir_p(dir, mode: 0700)
    with_order(fields(record(@run))['bf.order_name']) do
      File.open(File.join(dir, lock_id), 'a', 0600) do |lock|
        lock.flock(File::LOCK_EX)
        settle
      end
    end
  end

  def settle
    source = record(@run)
    meta = fields(source)
    @stopped = []
    round = RunRound.current(meta) if @track == 'pipeline'
    if source['status'] == 'closed' && meta['bf.abort_requested'].to_s != 'true'
      raise 'run already finished'
    end
    unless meta['bf.abort_finished'].to_s == 'true'
      command(*@bd, 'update', @run, '--if-status', source.fetch('status'), '--set-metadata', 'bf.abort_requested=true')
      cancel_graph(source)
      Preview.new(@city, @name, @run).stop unless @track == 'witness'
    end
    published = published_change(round) if @track == 'pipeline'
    return finish_published(source, published, round) if published
    return end_round(source, round) if round
    unless meta['bf.abort_finished'].to_s == 'true'
      extra = case @track
      when 'qa' then ['--set-metadata','bf.qa_state=aborted','--set-metadata','bf.qa_message=Aborted by operator']
      when 'witness' then ['--set-metadata','bf.review_outcome=cancel','--set-metadata','bf.verdict=cancel','--set-metadata',"bf.review_finished_at=#{Time.now.utc.iso8601}"]
      else ['--set-metadata','bf.phase=aborted']
      end
      close_bead(record(@run), extra + ['--set-metadata', 'bf.abort_finished=true'])
      raise 'run changed while closing; retry abort to finish' unless fields(record(@run))['bf.abort_finished'].to_s == 'true'
    end
    retained, branches, reasons = clean_worktrees
    {'runId'=>@run,'track'=>@track,'stoppedSessions'=>@stopped.uniq,'retainedWorktrees'=>retained,'keptBranches'=>branches,
     'retainedReasons'=>reasons}
  end

  # What the run or its ROUND published before this abort, or nil. The gate may
  # have been cut off before it recorded the publication or closed the run, and
  # an older pack marked such a run aborted.
  def published_change(round)
    @meta = fields(record(@run))
    known = recorded_publication
    base = @meta['bf.rework_base'].to_s
    return known if known && (!round || (REVISION.match?(base) && known['head'] != base))
    pushing = REVISION.match?(@meta[RunRound::PUSHING].to_s)
    return unless pushing || REVISION.match?(@meta['bf.verified_head'].to_s)
    unrecorded_publication
  rescue StandardError => e
    raise unless @meta
    raise "the run's work has stopped, but whether it already published #{@meta[RunRound::PUSHING][0, 12]} could not be read: " \
      "#{e.message.lines.first.to_s.strip}. Abort the run again once origin and the forge answer" if pushing
  end

  # A published run is finished, not aborted: its change exists. Work that is
  # not in the change moves to branches of its own.
  def finish_published(source, published, round)
    label = round ? "#{round[:kind]}-#{round[:number]}" : 'publication'
    saved, retained, reasons = set_back_worktrees(published.fetch('head'), label)
    command(*@bd, 'update', @run, '--status', 'closed', '--force', '--if-status', source.fetch('status'),
            '--metadata', JSON.generate(publication_attrs(published)))
    final = record(@run)
    raise 'run changed while closing; retry abort to finish' unless final['status'] == 'closed' && fields(final)['bf.phase'] == 'draft'
    {'runId'=>@run,'track'=>@track,'stoppedSessions'=>@stopped.uniq,'retainedWorktrees'=>retained,'keptBranches'=>[],
     'retainedReasons'=>reasons,'alreadyPublished'=>true,'publishedHead'=>published.fetch('head'),
     'proposalUrl'=>published.fetch('url'),'savedBranches'=>saved}
  end

  def end_round(source, round)
    meta = fields(record(@run))
    published = meta.fetch('bf.published_head')
    saved, retained, reasons = set_back_worktrees(published, "#{round[:kind]}-#{round[:number]}")
    return_to_published(source, meta, round)
    {'runId'=>@run,'track'=>@track,'stoppedSessions'=>@stopped.uniq,'retainedWorktrees'=>retained,'keptBranches'=>[],
     'retainedReasons'=>reasons,'abortedRound'=>"#{round[:kind]} #{round[:number]}",'publishedHead'=>published,'savedBranches'=>saved}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, name, rig, base, id, json = ARGV
    result = RunAbort.new(city, name, rig, base, id).abort
    if json == '1'
      puts JSON.generate(result)
    else
      if result['alreadyPublished']
        puts "Run #{result.fetch('runId')} had already published its change #{result.fetch('proposalUrl')} at #{result.fetch('publishedHead')[0, 12]}. It is finished, not aborted."
        result.fetch('savedBranches').each { |branch| puts "Work that is not in the change kept on branch: #{branch}" }
      elsif result['abortedRound']
        puts "Aborted #{result.fetch('abortedRound')} of run #{result.fetch('runId')}. The run is finished again at its published revision #{result.fetch('publishedHead')[0, 12]}."
        result.fetch('savedBranches').each { |branch| puts "Unfinished work kept on branch: #{branch}" }
      else
        puts "Aborted #{result.fetch('track')} #{result.fetch('runId')}."
      end
      result.fetch('retainedWorktrees').each { |tree| puts "Retained worktree: #{tree}" }
      result.fetch('keptBranches').each { |branch| puts "Kept branch: #{branch} (its checkout is gone, and its commits are not on origin)" }
    end
  rescue StandardError => e
    warn "abort: #{e.message}"
    exit 1
  end
end
