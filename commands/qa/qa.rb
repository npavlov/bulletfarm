require 'tempfile'
require 'uri'
require_relative '../../lib/design-flow'
require_relative '../../lib/run-round'
require_relative '../../lib/criteria'
require_relative '../env/preview'

class QAInfrastructureError < StandardError; end

# A failure after the QA run was recorded. It names the run, so the operator
# can retry the start (the next request reuses it) or abort it.
class QAStartError < StandardError
  attr_reader :qa
  def initialize(qa, message)
    @qa = qa
    super(message)
  end
end

class ManualQA < DesignFlow
  def initialize(city, name, rig, base, run)
    super
    @pack = File.expand_path('../..', __dir__)
  end

  def command(*args, input: '')
    super
  rescue StandardError => e
    raise QAInfrastructureError, e.message if args.first == @gc.first
    raise
  end

  def runs
    raw = command(*@bd, 'list', '--all', '--type', 'convoy', '--limit', '0', '--metadata-field', "bf.qa_source=#{@run}", '--json')
    JSON.parse(raw).select { |row| row.dig('metadata', 'bf.qa_source') == @run }
                   .sort_by { |row| [row['created_at'].to_s, row.fetch('id')] }.reverse
  end

  STATES = %w[preparing running done blocked aborted].freeze

  # A QA run as the panel, CLI and MCP read it. A record that is incomplete
  # or in an older format still reads: an unknown state is reported as
  # "unknown", a part that cannot be read is left out, and recordProblem says
  # exactly what is wrong with the record.
  def view(row)
    m = row['metadata'].is_a?(Hash) ? row['metadata'] : {}
    problems = []
    state = m['bf.qa_state'].to_s
    unless STATES.include?(state)
      problems << (state.empty? ? 'no QA state (bf.qa_state) is recorded' : "its QA state #{state.inspect} (bf.qa_state) is not a known state")
      state = 'unknown'
    end
    head = m['bf.qa_head'].to_s
    problems << 'no tested revision (bf.qa_head) is recorded' if head.empty?
    out = {'sourceRunId'=>@run, 'qaRunId'=>row.fetch('id'), 'headSha'=>head, 'state'=>state}
    out['automationName'] = m['bf.qa_order'] if m['bf.qa_order']
    out['changeNumber'] = m['bf.qa_change_number'].to_i if m['bf.qa_change_number']
    out['changeUrl'] = m['bf.qa_change_url'] if m['bf.qa_change_url']
    begin
      if (plan = m['bf.qa_plan']) && plan == File.join(qa_dir(row.fetch('id')), 'plan.json') &&
         File.file?(plan) && !File.symlink?(plan) && Digest::SHA256.file(plan).hexdigest == m['bf.qa_plan_sha256']
        scenarios = JSON.parse(File.binread(plan)).fetch('scenarios', [])
        raise 'scenarios are not a list' unless scenarios.is_a?(Array)
        out['plan'] = scenarios
      end
    rescue StandardError => e
      problems << "its QA plan cannot be read (#{e.message})"
    end
    out['summary'] = m['bf.qa_message'] if m['bf.qa_message']
    if (raw = m['bf.qa_report'])
      begin
        report = raw.is_a?(String) ? JSON.parse(raw) : raw
        raise 'not an object' unless report.is_a?(Hash)
        summary = report.fetch('summary')
        criteria = report['criteria']
        raise 'criteria are not a list' unless criteria.nil? || criteria.is_a?(Array)
        out['summary'] = summary
        out['criteria'] = criteria if criteria
        out['blockedReason'] = report['blocked_reason'] if report.key?('blocked_reason')
      rescue StandardError => e
        problems << "its QA report (bf.qa_report) cannot be read (#{e.message})"
      end
    end
    out['recordProblem'] = "The record of QA run #{row.fetch('id')} is incomplete: #{problems.join('; ')}." unless problems.empty?
    out
  end

  def history
    reports = runs.map { |row| view(row) }
    record(@run) if reports.empty? # an unknown id is refused, not a run without QA
    {'sourceRunId'=>@run, 'reports'=>reports}
  end

  def write(path, bytes)
    Tempfile.create('qa', File.dirname(path)) do |tmp|
      tmp.write(bytes)
      tmp.close
      File.rename(tmp.path, path)
    end
  end

  def set(id, fields)
    command(*@bd, 'update', id, '--metadata', JSON.generate(fields))
  end

  def qa_dir(id)
    File.join(@city, '.gc/bulletfarm/receipts', id)
  end

  def handoff(file, role)
    raise 'missing QA handoff receipt' unless file && File.file?(file) && !File.symlink?(file) &&
      File.dirname(File.realpath(file)) == File.realpath(qa_dir(@run))
    r = JSON.parse(File.binread(file))
    raise 'QA handoff belongs to another run' unless r['role'] == role && r['run_id'] == @run && r['status'] == 'done'
    r
  end

  def criteria(m, tree, spec)
    if m.fetch('bf.flow') == 'full'
      design = File.join(spec, 'design.md')
      raise 'published design differs from accepted design' unless File.file?(design) && !File.symlink?(design) &&
        Digest::SHA256.file(design).hexdigest == m.fetch('bf.design_sha256')
      plan = JSON.parse(command('/bin/bash', File.join(@pack, 'lib/plan.sh'), 'accepted', @city, @name, tree, spec,
                                m.fetch('bf.crew_policy') { m.fetch('bf.max_hands') }.to_s, @run))
      expected = plan.fetch('units').flat_map { |unit| unit.fetch('acceptance') }
      members = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--metadata-field', "bf.run_id=#{@run}", '--json'))
      unit_ids = plan.fetch('units').map { |unit| unit.fetch('id') }
      assignments = members.map { |row| row.fetch('metadata', {}) }.select { |meta| unit_ids.include?(meta['bf.unit_id']) && meta['bf.unit_paths'] && !RunRound.discarded?(meta, m) }
      files = assignments.group_by { |meta| meta.fetch('bf.unit_id') }.values.map do |rounds|
        rounds.max_by { |meta| meta.fetch('bf.rework_generation', 0).to_i }['bf.tester_receipt']
      end.compact
    else
      solo = handoff(m.fetch('bf.solo_receipt'), 'solo')
      expected = solo.fetch('acceptance').map { |entry| entry.fetch('criterion') }
      files = [m['bf.tester_receipt']].compact
    end
    # A criterion the operator changed since is exercised in its new text.
    changes = Criteria.changes(m)
    expected = expected.map { |text| Criteria.current(changes, text) }
    scenarios = files.uniq.flat_map { |path| Criteria.without_replaced(changes, handoff(path, 'tester')).fetch('manual_qa', []) }
    expected = (expected + scenarios.map { |s| s.fetch('criterion') }).uniq
    raise 'finished feature has no acceptance criteria' unless expected.any? && expected.all? { |s| s.is_a?(String) && !s.strip.empty? }
    {'criteria'=>expected, 'testerScenarios'=>scenarios}
  end

  # Every check that does not depend on the QA run, in a disposable detached
  # checkout of the published commit, before anything is recorded: the spec
  # folder, the accepted design and its criteria, and a confirmed profile
  # with a preview. A refused start leaves no QA run and no worktree behind.
  # Returns the profile digest the source feature ran with, when recorded.
  def validate(sha, source)
    require 'tmpdir'
    Dir.mktmpdir('bf-qa-check-') do |dir|
      tree = File.join(File.realpath(dir), 'tree')
      command('git', '-C', @rig, 'worktree', 'add', '--quiet', '--detach', tree, sha)
      begin
        rel = source.fetch('bf.spec_dir')
        path = File.expand_path(rel, tree)
        raise "the published revision has no spec folder #{rel}" unless File.directory?(path)
        spec = File.realpath(path)
        raise 'expected a spec folder inside the QA checkout' unless spec.start_with?(tree + '/')
        criteria(source, tree, spec)
        preview_profile(tree)
      ensure
        Open3.capture3('git', '-C', @rig, 'worktree', 'remove', '--force', tree)
        Open3.capture3('git', '-C', @rig, 'worktree', 'prune')
      end
    end
    pin = source['bf.profile_sha256'].to_s
    pin.match?(/\A[0-9a-f]{64}\z/) ? pin : nil
  end

  # The confirmed profile in TREE, as the feature that published it ran with
  # it, which must configure an isolated preview.
  def preview_profile(tree)
    profile = JSON.parse(command('/bin/bash', File.join(@pack, 'lib/profile.sh'), 'confirmed', @city, @name, tree, @run))
    raise 'the confirmed profile needs an isolated preview for Manual QA' unless profile['environment']
    profile
  end

  # After a failed start, remove the QA checkout when it holds nothing but the
  # published commit, so no stale worktree is left behind. A retry makes it again.
  def discard_worktree(qa, sha)
    tree = command('/bin/bash', '-c', '. "$1/worktree.sh"; target="$(_bf_worktree_path "$2" "$3" "$4/run")" || exit 1
      _bf_worktree_owned "$2" "$target" "bulletfarm/run-$4" && printf "%s" "$target"',
      'qa-discard', File.join(@pack, 'lib'), @rig, @base, qa).strip
    return if tree.empty?
    return unless command('git', '-C', tree, 'rev-parse', 'HEAD').strip == sha &&
                  command('git', '-C', tree, 'status', '--porcelain', '--untracked-files=no').empty?
    command('git', '-C', @rig, 'worktree', 'remove', '--force', tree)
    command('git', '-C', @rig, 'update-ref', '-d', "refs/heads/bulletfarm/run-#{qa}", sha)
    parent = File.dirname(tree)
    Dir.rmdir(parent) if Dir.empty?(parent)
  rescue StandardError
    nil # Not owned or already gone: nothing of this start to remove.
  end

  def worktree(qa, sha)
    tree = command('/bin/bash', '-c', '
      . "$1/worktree.sh"; target="$(_bf_worktree_path "$2" "$3" "$4/run")" || exit 1
      branch="bulletfarm/run-$4"
      if _bf_worktree_owned "$2" "$target" "$branch"; then printf "%s\n" "$target"
      else _bf_worktree_add "$2" "$target" "$branch" "$5"; fi
    ', 'qa-worktree', File.join(@pack, 'lib'), @rig, @base, qa, sha).strip
    raise 'QA worktree has moved off the published commit' unless command('git', '-C', tree, 'rev-parse', 'HEAD').strip == sha
    tree
  end

  def with_source_lock
    lock_dir = File.join(@city, '.gc/bulletfarm/qa-locks', @name)
    FileUtils.mkdir_p(lock_dir, mode: 0700)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      yield
    end
  end

  def automation_metadata
    name = ENV['BF_QA_AUTOMATION']
    return {} if name.to_s.empty?
    number = ENV['BF_QA_CHANGE_NUMBER'].to_s
    url = ENV['BF_QA_CHANGE_URL'].to_s
    uri = URI.parse(url)
    unless name.match?(/\Aqa-[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/) && number.match?(/\A[1-9][0-9]*\z/) &&
           %w[http https].include?(uri.scheme) && uri.host && uri.userinfo.nil?
      raise 'invalid QA automation metadata'
    end
    {'bf.qa_order'=>name, 'bf.qa_change_number'=>number, 'bf.qa_change_url'=>url}
  rescue URI::InvalidURIError
    raise 'invalid QA automation metadata'
  end

  def dispatch
    automation = automation_metadata
    with_source_lock do
      source = record(@run)
      m = source.fetch('metadata')
      sha = m.fetch('bf.published_head', '')
      unless source['issue_type'] == 'convoy' && source['status'] == 'closed' && m['bf.phase'] == 'draft' &&
             m['bf.rig'] == @name && %w[full direct].include?(m['bf.flow']) && /\A[a-f0-9]{40}([a-f0-9]{24})?\z/.match?(sha)
        raise 'Manual QA requires a finished feature with a published revision on this rig'
      end
      active = runs.find { |row| row['status'] != 'closed' && row.dig('metadata','bf.qa_head') == sha }
      closed = nil
      if active
        unless automation.empty? || %w[done blocked].include?(active.dig('metadata', 'bf.qa_state'))
          existing = active.fetch('metadata')
          automation.each do |key, value|
            raise 'active QA run belongs to another automation or change' if existing[key] && existing[key].to_s != value
          end
          set(active.fetch('id'), automation)
          active = record(active.fetch('id'))
        end
        state = active.dig('metadata', 'bf.qa_state')
        return view(active) if state == 'running'
        if %w[done blocked].include?(state)
          # A finished result left open. Once the new run's checks pass it is
          # closed and a new run starts: the answer names both, never the old
          # run as if it had just started. A refused start changes nothing.
          closed = active.fetch('id')
          active = nil
        end
      end
      qa = active && active.fetch('id')
      unless qa
        pin = validate(sha, m)
        command(*@bd, 'close', closed, '--reason', 'Complete recorded QA result') if closed
        attrs = {'bf.rig'=>@name, 'bf.qa_source'=>@run, 'bf.qa_head'=>sha, 'bf.qa_state'=>'preparing'}.merge(automation)
        # QA builds the feature's published commit with the profile the feature ran with.
        attrs['bf.profile_sha256'] = pin if pin
        qa = command(*@bd, 'create', "Manual QA: #{source.fetch('title')}", '--type', 'convoy', '--labels', 'owned',
                     '--metadata', JSON.generate(attrs), '--silent').strip
      end
      raise 'invalid QA convoy id' unless /\A[a-z0-9][a-z0-9-]*\z/.match?(qa)
      begin
        prepare(qa, sha, m)
      rescue StandardError => e
        # Once cooked, a native workflow can be executing immediately. Preserve
        # its live environment and let the next request reconcile the attachment.
        # Otherwise stop the preview and remove the checkout. The run stays
        # open and named, like a dispatch that did not start: a retry reuses
        # it, and abort discards it.
        begin
          assignment = "#{qa}-exercise"
          edges = JSON.parse(command(*@bd, 'list', '--all', '--id', assignment, '--json')).first
          unless edges && record(assignment).fetch('dependencies', []).any? { |d| d['dependency_type'] == 'blocks' }
            Preview.new(@city, @name, qa).stop
            discard_worktree(qa, sha)
            set(qa, 'bf.qa_message'=>e.message)
          end
        rescue StandardError
          nil # The start failure is the one to report.
        end
        raise QAStartError.new(qa, closed ? "#{e.message} (finished QA run #{closed} was closed first)" : e.message)
      end
      out = view(record(qa))
      out['closedQaRunId'] = closed if closed
      out
    end
  end

  def prepare(qa, sha, source)
    tree = worktree(qa, sha)
    rel = source.fetch('bf.spec_dir')
    spec = File.realpath(File.expand_path(rel, tree))
    raise 'expected a spec folder inside the QA checkout' unless File.directory?(spec) && spec.start_with?(tree + '/')
    dir = qa_dir(qa)
    FileUtils.mkdir_p(dir, mode: 0700)
    inputs = criteria(source, tree, spec)
    expected = File.join(dir, 'criteria.json')
    write(expected, JSON.generate(inputs))
    profile = preview_profile(tree)
    # Start the supervisor in a separate process. It must not inherit the
    # source-run lock that serializes concurrent operator requests.
    preview = JSON.parse(command(RbConfig.ruby, '--disable-gems', File.join(@pack, 'commands/env/preview.rb'),
      'start', @city, @name, qa, tree, '1', input: JSON.generate(profile)))
    # A slow build goes on starting while the plan is written; its gate waits.
    raise "QA preview could not start: #{preview['message']}" unless %w[starting running].include?(preview['state']) && !preview['url'].empty?
    gate = command('/bin/bash', File.join(__dir__, 'gate.sh'), 'install', @city, @name, @rig, @base, qa, @run).strip
    assign = "#{qa}-exercise"
    rows = JSON.parse(command(*@bd, 'list', '--all', '--id', assign, '--json'))
    if rows.empty?
      command(*@bd, 'create', "Exercise #{@run}", '--id', assign, '--silent', '--metadata', JSON.generate('bf.run_id'=>qa))
    end
    row = record(assign)
    raise 'unrelated QA assignment' unless row.dig('metadata', 'bf.run_id') == qa
    roots = row.fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected extra QA workflow' if roots.size > 1
    set(qa, 'bf.qa_tree'=>tree, 'bf.qa_expected'=>Digest::SHA256.file(expected).hexdigest)
    if roots.empty?
      vars = {'reviewer'=>"#{@name}/bulletfarm.manual-qa", 'planner'=>"#{@name}/bulletfarm.qa-planner", 'source_run'=>@run,'qa_run'=>qa, 'head'=>sha,'tree'=>tree,
              'spec'=>spec,'criteria'=>expected,'url'=>preview.fetch('url'),'receipts'=>dir,'gate'=>gate}
      root = JSON.parse(command(*@gc, 'formula', 'cook', 'bulletfarm-qa', '--attach', assign,
        *vars.flat_map { |k,v| ['--var', "#{k}=#{v}"] }, '--json')).fetch('root_id')
    else
      root = roots.first.fetch('id')
      raise 'unexpected attached workflow' unless record(root).dig('metadata','gc.formula_name') == 'bulletfarm-qa'
    end
    set(qa, 'bf.qa_state'=>'running','bf.qa_workflow'=>root)
  end

  # Scenarios need a ready local build. Its supervisor bounds how long one
  # may be starting.
  def await_preview(qa)
    preview = Preview.new(@city, @name, qa)
    state = preview.status
    while state['state'] == 'starting'
      sleep 1
      state = preview.status
    end
    raise "The local build did not start: #{state['message']}" if state['state'] == 'failed'
  end

  def finish(qa)
    row = record(qa)
    m = row.fetch('metadata')
    raise 'wrong QA source' unless m['bf.qa_source'] == @run
    if row['status'] == 'closed'
      return if m['bf.qa_state'] == 'done'
      raise view(row)['blockedReason'] || view(row)['summary'] || 'QA run is closed'
    end
    id = ENV.fetch('GC_BEAD_ID')
    raise 'invalid QA iteration' unless /\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/.match?(id)
    it = record(id).fetch('metadata')
    role = it['bf.role']
    raise 'QA gate was invoked for a different iteration' unless it['bf.run_id'] == qa && it['bf.qa_source'] == @run && %w[qa-planner manual-qa].include?(role)
    dir = qa_dir(qa)
    path = File.join(dir, id + '.json')
    begin
      receipt = role == 'qa-planner' ? check_plan(path, it, m, dir, qa, id) : check_report(path, it, m, dir, qa, id)
      if role == 'qa-planner' && receipt['status'] == 'done'
        plan = File.join(dir, 'plan.json')
        await_preview(qa)
        write(plan, JSON.generate(receipt))
        set(qa, 'bf.qa_plan'=>plan, 'bf.qa_plan_sha256'=>Digest::SHA256.file(plan).hexdigest)
        return
      end
    rescue QAInfrastructureError
      raise
    rescue StandardError => e
      Preview.new(@city, @name, qa).stop
      set(qa, 'bf.qa_state'=>'blocked','bf.qa_message'=>e.message)
      command(*@bd, 'close', qa, '--reason', 'QA report validation failed')
      raise
    end
    Preview.new(@city, @name, qa).stop
    set(qa, 'bf.qa_report'=>JSON.generate(receipt),'bf.qa_state'=>receipt.fetch('status'))
    command(*@bd, 'close', qa, '--reason', receipt.fetch('summary'))
    raise receipt.fetch('blocked_reason') if receipt['status'] == 'blocked'
  end

  # The gate cannot check this step, and gc starts nothing after it: release
  # the preview and say so on the run, as far as the store can be reached.
  def give_up(qa, reason)
    return if record(qa)['status'] == 'closed'
    set(qa, 'bf.qa_state'=>'blocked', 'bf.qa_message'=>reason)
    command(*@bd, 'close', qa, '--reason', 'QA gate could not run')
  rescue StandardError => e
    warn "qa: could not record why QA stopped: #{e.message}"
  ensure
    Preview.new(@city, @name, qa).stop
  end

  def check_plan(path, iteration, m, dir, qa, id)
    raise 'missing regular QA plan receipt' unless File.file?(path) && !File.symlink?(path)
    raw = File.binread(path)
    raise 'QA plan receipt exceeds 64 KiB' if raw.bytesize > 65_536
    r = JSON.parse(raw)
    attempt = Integer(iteration.fetch('gc.attempt', 1))
    Tempfile.create('qa-plan-receipt', dir) do |tmp|
      tmp.write(raw)
      tmp.flush
      _out, error, code = Open3.capture3('/bin/bash', '-c',
        '. "$1/receipt.sh"; bf_receipt_check qa-planner "$2" "$3" "$4" "$5"',
        'qa-plan-receipt', File.join(@pack, 'lib'), tmp.path, qa, id, attempt.to_s)
      raise QAInfrastructureError, 'QA receipt checker is unavailable' if code.exitstatus == 75
      raise "QA receipt checker: #{error.strip}" if code.exitstatus == 2
      raise "invalid QA plan receipt: #{error.strip}" unless code.exitstatus == (r['status'] == 'blocked' ? 3 : 0)
    end
    raise 'QA plan differs from the feature or published revision' unless r['source_run_id'] == @run && r['head_sha'] == m.fetch('bf.qa_head')
    return r if r['status'] == 'blocked'
    expected = File.join(dir, 'criteria.json')
    raise 'QA criteria changed' unless File.file?(expected) && !File.symlink?(expected) && Digest::SHA256.file(expected).hexdigest == m.fetch('bf.qa_expected')
    wanted = JSON.parse(File.binread(expected)).fetch('criteria')
    scenarios = r.fetch('scenarios')
    raise 'QA plan must cover every assigned criterion exactly once' unless scenarios.map { |s| s.fetch('criterion') }.sort == wanted.sort
    raise 'QA plan scenario IDs must be unique' unless scenarios.map { |s| s.fetch('id') }.uniq.size == scenarios.size
    r
  end

  def check_report(path, iteration, m, dir, qa, id)
    raise 'missing regular QA receipt' unless File.file?(path) && !File.symlink?(path)
    raw = File.binread(path)
    raise 'QA receipt exceeds 64 KiB' if raw.bytesize > 65_536
    r = JSON.parse(raw)
    attempt = Integer(iteration.fetch('gc.attempt', 1))
    Tempfile.create('qa-receipt', dir) do |tmp|
      tmp.write(raw)
      tmp.flush
      _out, error, code = Open3.capture3('/bin/bash', '-c',
        '. "$1/receipt.sh"; bf_receipt_check manual-qa "$2" "$3" "$4" "$5"',
        'qa-receipt', File.join(@pack, 'lib'), tmp.path, qa, id, attempt.to_s)
      raise QAInfrastructureError, 'QA receipt checker is unavailable' if code.exitstatus == 75
      raise "QA receipt checker: #{error.strip}" if code.exitstatus == 2
      raise "invalid QA receipt: #{error.strip}" unless code.exitstatus == (r['status'] == 'blocked' ? 3 : 0)
    end
    raise 'QA receipt differs from the feature or published revision' unless r['source_run_id'] == @run && r['head_sha'] == m.fetch('bf.qa_head')
    return r if r['status'] == 'blocked'
    tree = m.fetch('bf.qa_tree')
    raise 'QA checkout moved or tracked source changed' unless command('git', '-C', tree, 'rev-parse', 'HEAD').strip == r['head_sha'] &&
      command('git', '-C', tree, 'status', '--porcelain', '--untracked-files=no').empty?
    expected = File.join(dir, 'criteria.json')
    raise 'QA criteria changed' unless File.file?(expected) && !File.symlink?(expected) && Digest::SHA256.file(expected).hexdigest == m.fetch('bf.qa_expected')
    wanted = JSON.parse(File.binread(expected)).fetch('criteria')
    raise 'QA report must cover every assigned criterion exactly once' unless r.fetch('criteria').map { |item| item.fetch('criterion') }.sort == wanted.sort
    plan_path = m.fetch('bf.qa_plan')
    raise 'QA plan is missing or changed' unless plan_path == File.join(dir, 'plan.json') && File.file?(plan_path) && !File.symlink?(plan_path) &&
      Digest::SHA256.file(plan_path).hexdigest == m.fetch('bf.qa_plan_sha256')
    scenarios = JSON.parse(File.binread(plan_path)).fetch('scenarios').to_h { |scenario| [scenario.fetch('id'), scenario] }
    trace = File.join(dir, 'interactions.jsonl')
    entries = File.file?(trace) ? File.foreach(trace).map { |line| JSON.parse(line) } : []
    raise 'QA interaction trace contains an ambiguous duplicate ID' unless entries.map { |entry| entry['id'] }.uniq.size == entries.size
    interactions = entries.to_h { |entry| [entry.fetch('id'), entry] }
    r.fetch('criteria').each do |entry|
      scenario = scenarios[entry['scenario_id']]
      raise 'QA result does not match its planned scenario' unless scenario && scenario.fetch('criterion') == entry.fetch('criterion')
      refs = entry.fetch('interaction_ids', [])
      raise 'pass and fail require an observed QA interaction' if entry['result'] != 'untested' && refs.empty?
      raise 'QA report cites an unavailable interaction' unless (refs - interactions.keys).empty?
      refs.each do |ref|
        observed = interactions.fetch(ref)
        kind = observed.fetch('kind', 'http')
        raise 'QA evidence driver differs from the plan' unless kind == scenario.fetch('driver')
        raise 'QA evidence belongs to another scenario, action or execution attempt' unless observed['scenario_id'] == scenario.fetch('id') &&
          observed['bead_id'] == r.fetch('bead_id') && observed['attempt'] == r.fetch('attempt') && observed['action'] == scenario.fetch('action')
        next unless kind == 'browser' && observed['screenshot']
        shot = observed.fetch('screenshot')
        evidence = File.realpath(File.join(dir, shot.fetch('path')))
        raise 'QA screenshot is outside its evidence directory' unless evidence.start_with?(File.join(dir, 'evidence') + '/') && File.file?(evidence)
        raise 'QA screenshot digest differs' unless Digest::SHA256.file(evidence).hexdigest == shot.fetch('sha256')
      end
    end
    r
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    action, city, rig, root, base, source, json, qa = ARGV
    flow = ManualQA.new(city, rig, root, base, source)
    case action
    when 'start' then state = flow.dispatch
    when 'reports' then state = flow.history
    when 'gate'
      attempt = ENV.fetch('GC_BEAD_ID')
      GateRetry.start(city, attempt, run: qa, step: 'qa')
      begin
        step = flow.record(attempt).fetch('metadata')
        GateRetry.name(run: qa, step: step.fetch('gc.step_id', 'qa'))
        control = step['gc.logical_bead_id'].to_s
        GateRetry.timeout = flow.record(control).fetch('metadata')['gc.check_timeout'] unless control.empty?
        GateRetry.watch(-> { flow.give_up(qa, 'The QA gate ran out of time before it could check the receipt') }) do
          flow.with_source_lock { flow.finish(qa) }
        end
      rescue QAInfrastructureError => e
        flow.give_up(qa, "The QA gate could not check the receipt: #{GateRetry.line(e.message)}")
        raise
      ensure
        GateRetry.finish
      end
      exit 0
    else abort 'unknown QA action'
    end
    if json == '1'
      puts JSON.generate(state)
    else
      reports = state.fetch('reports') { [state] }
      puts "No Manual QA runs for #{source}." if reports.empty?
      reports.each do |report|
        puts "Closed finished Manual QA #{report['closedQaRunId']} before starting a new run." if report['closedQaRunId']
        puts "Manual QA #{report.fetch('qaRunId')}  #{report.fetch('state')}  #{report.fetch('headSha')}"
        puts report['recordProblem'] if report['recordProblem']
        puts report['summary'] if report['summary']
        puts report['blockedReason'] if report['blockedReason']
        report.fetch('criteria', []).each do |entry|
          puts "  [#{entry.fetch('result')}] #{entry.fetch('criterion')}"
          puts "    #{entry.fetch('action')} — #{entry.fetch('evidence')}"
        end
      end
    end
  rescue QAStartError => e
    warn "qa: #{e.message}"
    warn "qa: run #{e.qa} did not start. Retry with bulletfarm qa #{source}, or abort it with bulletfarm abort #{e.qa}"
    exit 1
  rescue QAInfrastructureError => e
    warn "qa: #{e.message}"
    exit(action == 'gate' ? 75 : 1)
  rescue StandardError => e
    warn "qa: #{e.message}"
    exit 1
  end
end
