require 'tempfile'
require 'time'
require_relative 'design-flow'
require_relative 'check-results'
require_relative 'gate-halt'
require_relative 'project-command'
require_relative 'local-paths'
require_relative 'verification'
require_relative 'criteria'
require_relative 'run-round'
require_relative 'run-publication'

class GateRejected < StandardError; end

# A required final check whose prerequisites do not hold on this host: a
# setting a person fixes, never a reason to run the agent again.
class FinalCheckSetting < StandardError; end

# A program the profile's commands need is not there for gates.
class MissingProgram < StandardError; end

# Origin refused the push's credentials: a person must give the gate
# credentials it can read. The messages are those lib/rig-credentials.sh matches for
# preflight's push check (BF_PUSH_AUTH_PATTERN).
class PushAuthError < StandardError
  PATTERN = Regexp.new(['authentication failed', 'invalid username or (password|token)',
    'could not read (username|password)', 'terminal prompts disabled', 'password authentication is not supported',
    'http basic: access denied', 'permission denied \(publickey', 'returned error: 40[13]',
    'permission to [^ ]+ denied', 'bad credentials', 'not allowed to push'].join('|'), Regexp::IGNORECASE)

  def self.match?(text)
    PATTERN.match?(text)
  end

  # The line worth reporting, without credentials a URL may carry.
  def self.line(text)
    lines = text.lines.map(&:strip).reject(&:empty?)
    (lines.find { |l| PATTERN.match?(l) } || lines.find { |l| l.match?(/\A(fatal|error):/) } || lines.last || 'no output').gsub(%r{://[^/@\s]*@}, '://')
  end
end

# Origin answered and refused the commit (a hook, a moved branch): no outage.
class PushRejected < StandardError; end

class RunGate < DesignFlow
  include RunPublication

  def reject(message)
    raise GateRejected, message
  end

  # The forge's own answers: settings a person fixes, never an outage.
  FORGE_SETTINGS = [ForgeConfigError, ForgeAuthError].freeze

  # Every forge call of this gate may be repeated: it reads, or it opens the
  # draft of a branch, which the forge allows once (the open one is returned).
  # The description is the exception, see refresh_verification.
  def forge(*args)
    return super if @forge_once
    GateRetry.repeat('forge', final: FORGE_SETTINGS) { super }
  end

  # Repeats several forge calls together, from the first one.
  def forge_together
    GateRetry.repeat('forge', final: FORGE_SETTINGS) do
      @forge_once = true
      yield
    ensure
      @forge_once = false
    end
  end

  def verify_head(sha, message)
    reject(message) unless sha.is_a?(String) && sha.match?(/\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/) &&
      system('git', '-C', @tree, 'merge-base', '--is-ancestor', sha, 'HEAD')
  end

  # Whether the branch changes anything but what the operator's answers,
  # corrections and changed criteria wrote. A correction can be the last commit
  # above Solo's work.
  def implemented?(head)
    data = load_questions
    ours = ['questions.md', Criteria::FILE, *data.fetch('spec_changes', []), *data.fetch('corrections').map { |c| c['spec'] }.compact].uniq
    folder = @spec.delete_prefix(@tree).delete_prefix('/')
    out = ours.map { |name| ":(exclude,top,literal)#{folder.empty? ? name : File.join(folder, name)}" }
    !command('git', '-C', @tree, 'diff', '--name-only', field('implementation_base'), head, '--', '.', *out).empty?
  end

  def verify_units(receipt)
    convoy = field('unit_convoy')
    units = record(convoy).fetch('dependencies').select { |d| d['dependency_type'] == 'tracks' }
    assignments = inspect_design.fetch('plan').fetch('units').to_h { |u| [u.fetch('id'), u] }
    planned = assignments.keys
    selected = JSON.parse(@meta.fetch('bf.rework_units', '[]'))
    planned &= selected unless selected.empty?
    claimed = receipt.fetch('units').map { |u| u.fetch('unit_id') }
    reject('integration receipt must cover every planned unit once') unless planned.sort == claimed.sort
    members = []
    units.each do |d|
      row = record(d.fetch('id'))
      m = row.fetch('metadata')
      unit = m.fetch('bf.unit_id')
      members << unit
      reject("unit #{unit} has not passed") unless row['status'] == 'closed' && m['bf.run_id'] == @run
      plan_unit = assignments.fetch(unit)
      if plan_unit.key?('role')
        reject("unit #{unit} disagrees with its approved specialist assignment") unless
          m['bf.implementation_role'] == plan_unit.fetch('role') && m['bf.tester'].to_s == plan_unit.fetch('tester').to_s
      end
      head = m.fetch(m['bf.tester'].to_s == 'true' ? 'bf.tested_head' : 'bf.hand_head')
      verify_head(head, "the run branch is missing the verified tip of #{unit}")
      entry = receipt.fetch('units').find { |u| u['unit_id'] == unit }
      entry.fetch('commits').each do |sha|
        verify_head(sha, "reported unit commit #{sha} is missing")
        reject("reported commit is outside unit #{unit}") unless system('git', '-C', @tree, 'merge-base', '--is-ancestor', sha, head)
        reject("reported commit #{sha} is not #{unit}'s own: the branch held it before the unit started") if
          system('git', '-C', @tree, 'merge-base', '--is-ancestor', sha, m.fetch('bf.base_commit'))
      end
    end
    reject('unit convoy does not match the accepted design') unless planned.sort == members.sort
    receipt.fetch('integration_commits').each { |c| verify_head(c.fetch('sha'), 'reported integration commit is missing') }
    reject('the approved design was changed during implementation') unless Digest::SHA256.file(@design).hexdigest == field('design_sha256')
  end

  # The planned acceptance criteria and the receipts that say what verified
  # them: Solo's and the Tester's of a direct run, or each design unit's from
  # the latest round that built it (a rework may have built only some units;
  # an aborted one left nothing in the run). Solo's receipt of a light rework
  # adds to its units'. Criteria count in the text the operator last gave them.
  def acceptance_receipts
    @acceptance_receipts ||= if field('flow') == 'direct'
      files = [['solo', @meta['bf.solo_receipt']]]
      files << ['tester', @meta['bf.tester_receipt']] if field('tester').to_s == 'true'
      [[], files.map { |role, path| receipt_source(role, nil, path) }.compact]
    else
      units = accepted_plan.fetch('units')
      rows = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--metadata-field', "bf.run_id=#{@run}", '--json'))
      built = rows.map { |row| row.fetch('metadata', {}) || {} }.select { |m| m['bf.unit_id'] && m['bf.unit_paths'] && !RunRound.discarded?(m, @meta) }.group_by { |m| m['bf.unit_id'] }
      changes = Criteria.changes(@meta)
      planned = units.flat_map do |u|
        (u.fetch('acceptance') + u.fetch('security_acceptance', [])).map { |criterion| {unit: u.fetch('id'), criterion: Criteria.current(changes, criterion)} }
      end
      receipts = units.flat_map do |u|
        unit = u.fetch('id')
        m = built.fetch(unit, []).max_by { |meta| meta.fetch('bf.rework_generation', 0).to_i } || {}
        hand = receipt_source(m.fetch('bf.implementation_role', 'implementer'), unit, m['bf.implementer_receipt'])
        [hand, (receipt_source('tester', unit, m['bf.tester_receipt']) if m['bf.tester'].to_s == 'true')].compact
      end
      receipts.each { |source| source[:receipt] = Criteria.without_replaced(changes, source[:receipt]) }
      [planned, receipts + light_receipts(planned)]
    end
  end

  # Solo names criteria, not units: its receipt speaks for each unit whose
  # criteria it reports.
  def light_receipts(planned)
    solo = receipt_source('solo', nil, @meta['bf.solo_receipt']) or return []
    planned.group_by { |p| p[:unit] }.map do |unit, criteria|
      keys = criteria.map { |p| Criteria.key(p[:criterion]) }
      entries = solo[:receipt].fetch('acceptance', []).select { |entry| keys.include?(Criteria.key(entry['criterion'])) }
      solo.merge(unit: unit, receipt: solo[:receipt].merge('acceptance' => entries)) unless entries.empty?
    end.compact
  end

  # The operator's changes of acceptance criteria hold for the agent, the
  # Tester and this gate alike.
  def verify_criteria(role, receipt)
    changes = Criteria.changes(@meta)
    return if changes.empty?
    file = File.join(@spec, Criteria::FILE)
    reject("#{Criteria::FILE} records the operator's decisions; restore it") unless
      File.file?(file) && !File.symlink?(file) && File.read(file, encoding: 'UTF-8') == Criteria.render(changes)
    problem = Criteria.problem(changes, receipt) if %w[solo tester].include?(role)
    reject(problem) if problem
  end

  # An update merged other people's work under the implemented design, and a
  # light rework builds no unit: the units keep their criteria, while the paths
  # they list may have moved.
  def accepted_plan
    return inspect_design.fetch('plan') unless updating? || light_rework?
    JSON.parse(command('/bin/bash', File.join(__dir__, 'plan.sh'), 'accepted', @city, @name, @tree, @spec, crew_policy, @run))
  end

  # The run was last reopened by an update, not by a rework.
  def updating?
    base = @meta['bf.update_base'].to_s
    !base.empty? && base == @meta['bf.rework_base']
  end

  # A receipt that is gone or unreadable leaves its criteria not recorded.
  def receipt_source(role, unit, path)
    return unless path.is_a?(String) && File.file?(path)
    receipt = JSON.parse(File.read(path))
    {role: role, unit: unit, receipt: receipt} if receipt.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end

  # The environment of the project's checks: not the gate's own state, but the
  # results of earlier gates of this run (lib/check-results.rb).
  def checks_env
    GateRetry::PROJECT.merge(CheckResults::VARIABLE => CheckResults.handover(@city, @run))
  end

  # lib/profile.sh final-checks MODE on the run checkout: [results, status].
  def final_checks_json(mode)
    output, status = Open3.capture2(checks_env, '/bin/bash', File.join(__dir__, 'profile.sh'), 'final-checks', mode, @city, @name, @tree)
    raise "final checks could not run (#{status.exitstatus})" unless (mode == 'probe' ? [0] : [0, 1, 3]).include?(status.exitstatus)
    [JSON.parse(output), status.exitstatus]
  end

  # Before any check runs or anything is pushed: a required final check this
  # host cannot run stops the step for a person.
  def final_prerequisites(head)
    probed, = final_checks_json('probe')
    missing = probed.reject { |c| c['available'] || c['advisory'] }
    return if missing.empty?
    record_verification(head, [], probed.map do |c|
      {'name' => c['name'], 'command' => c['command'], 'verifies' => c['verifies'], 'advisory' => c['advisory'],
       'result' => 'skipped', 'exit_code' => nil, 'reason' => c['reason'] || 'not run: a required final check cannot run on this host'}
    end)
    raise FinalCheckSetting, missing_setting(missing)
  end

  def missing_setting(missing)
    missing.map do |c|
      "#{c['name']} cannot run on this host: #{c['reason']}. Make its prerequisite available to gates, or set " \
        "#{c['name']}.advisory = true in .bulletfarm/profile.toml to record it as skipped in runs dispatched after you approve that profile"
    end.join('; ')
  end

  # What the final gate verified, on the run: every command with its result,
  # also one an earlier gate ran, the final checks it skipped, each acceptance
  # criterion with what verified it, and the scenarios left to Manual QA.
  def record_verification(head, checks, finals)
    commands = checks.map do |c|
      {name: c['name'], command: c['command'], final: false, advisory: false, result: c['exit_code'] == 0 ? 'passed' : 'failed',
       exit_code: c['exit_code'], reason: c['reason']}.compact
    end
    commands += finals.map do |c|
      {name: c['name'], command: c['command'], final: true, advisory: c['advisory'] == true, verifies: c['verifies'],
       result: c['result'], exit_code: c['exit_code'], reason: c['reason']}.compact
    end
    planned, receipts = acceptance_receipts
    criteria = Verification.criteria(planned, receipts, commands)
    verified = criteria.select { |c| c[:state] == 'verified' }.map { |c| [c[:unit], Verification.criterion_key(c[:criterion])] }
    manual = receipts.flat_map { |r| r[:receipt].fetch('manual_qa', []).map { |m| [r[:unit], m] } }
                     .reject { |unit, m| verified.include?([unit, Verification.criterion_key(m.fetch('criterion'))]) }
                     .map { |_, m| {criterion: m.fetch('criterion'), reason: m['reason'].to_s} }.uniq
    update('verification' => JSON.generate(head: head, recorded_at: Time.now.utc.iso8601, commands: commands,
                                           criteria: criteria, manual_qa: manual))
  end

  def missing_program(checks)
    check = checks.find { |c| c['missing'] }
    raise MissingProgram, ProjectCommand.missing_reason(check['name'], check['command'], check['missing']) if check
  end

  def full_checks(head, final: false)
    reject('run branch must be clean') unless command('git', '-C', @tree, 'status', '--porcelain', '--untracked-files=all').empty?
    final_prerequisites(head) if final
    output, status = Open3.capture2(checks_env, '/bin/bash', File.join(__dir__, 'profile.sh'), 'run-checks', @city, @name, @tree)
    STDOUT.write(output)
    unless status.success?
      raise 'profile checks could not run' if [2, 75, 126, 127].include?(status.exitstatus)
      checks = JSON.parse(output)
      missing_program(checks)
      record_verification(head, checks, []) if final
      reject('project profile checks failed')
    end
    if final
      finals, code = final_checks_json('run')
      record_verification(head, JSON.parse(output), finals)
      raise FinalCheckSetting, missing_setting(finals.select { |c| c['result'] == 'skipped' && !c['advisory'] && c['reason'].to_s.start_with?('prerequisite') }) if code == 3
      failed = finals.select { |c| c['result'] == 'failed' && !c['advisory'] }
      missing_program(failed)
      reject("final checks failed: #{failed.map { |c| c['name'] }.join(', ')}") unless failed.empty?
    end
    reject('run changed during verification') unless command('git', '-C', @tree, 'rev-parse', 'HEAD').strip == head &&
      command('git', '-C', @tree, 'status', '--porcelain', '--untracked-files=all').empty?
  end

  # The draft description with what the final gate verified: each command
  # and its result, each acceptance criterion and what verified it, and what
  # was left to Manual QA.
  def verified_body(body)
    out = File.join(File.dirname(body), "verified-#{File.basename(body)}")
    write_text(out, Verification.splice(File.read(body, encoding: 'UTF-8'), verification_section))
    out
  end

  def verification_section
    LocalPaths.hide(Verification.section(JSON.parse(field('verification'))), city: @city, rig: @rig, base: @base)
  end

  def write_text(path, text)
    Tempfile.create('draft', File.dirname(path)) do |t|
      t.binmode
      t.write(text)
      t.close
      File.rename(t.path, path)
    end
  end

  # An existing draft keeps its description except for the Verification
  # section, which states the revision just pushed. The whole description is
  # read first and sent back in one request, so a forge that fails leaves it
  # as it was. Both are repeated together: what a person wrote while the forge
  # was away is kept. A ready change is refreshed like a
  # draft and stays ready; one that merged or closed since the push keeps the
  # verification it was closed with.
  def refresh_verification(number, dir)
    forge_together do
      change = forge('bf_forge_read_body', number.to_s)
      unless change['state'] == 'open'
        warn "final gate: change #{number} is #{change['state']}; its description was left as it is"
        next
      end
      body = change['body']
      raise 'forge returned no description' unless body.is_a?(String)
      updated = Verification.splice(body, verification_section)
      next if updated == body
      file = File.join(dir, 'refreshed-description.md')
      write_text(file, updated)
      forge('bf_forge_update_body', number.to_s, file)
    end
  end

  # Push the verified revision to the run branch on origin. gc runs this gate
  # with HOME set to the city and no terminal: git reads only the rig's own
  # configuration, and its credential helper (the forge CLI) gets the CLI
  # configuration and tokens every forge call gets (lib/forge-env.sh). A
  # refused authentication is a setting only a person can fix; publish repeats
  # any other failed push for a while, unless origin rejected the commit.
  def push(head)
    out, err, status = forge_shell('bf_forge_exec', 'git', '-C', @tree, 'push', 'origin', "#{head}:refs/heads/#{@branch}",
                                   env: {'GIT_TERMINAL_PROMPT' => '0', 'GCM_INTERACTIVE' => 'never'})
    return if status.success?
    text = "#{err}\n#{out}"
    raise ForgeConfigError, err.strip if status.exitstatus == 2 && out.start_with?('{"error"')
    raise PushAuthError, PushAuthError.line(text) if PushAuthError.match?(text)
    rejected = text.lines.map(&:strip).find { |l| l.match?(/\[(remote )?rejected\]/) }
    raise PushRejected, "origin rejected the push: #{rejected}" if rejected
    raise "git push to origin failed (#{status.exitstatus}): #{PushAuthError.line(text)}"
  end

  def publish(title, body, head)
    reject("gate #{@meta['bf.unverified_gate']} was skipped; this run has unverified work") if @meta['bf.unverified_gate']
    if @meta['bf.rework_generation'] || @meta['bf.update_generation']
      base = field('rework_base')
      verify_head(base, 'rework no longer contains the previously published revision')
      reject('a republication needs a new verified revision') if head == base
      draft = forge('bf_forge_get_pr', field('pr_number').to_s)
      reject('the original change moved or closed before this publication') unless
        draft['state'] == 'open' && draft['source_branch'] == @branch && draft['target_branch'] == field('target') &&
        draft['url'] == field('pr_url') &&
        ([base, head, @meta['bf.published_head']].include?(draft['head_sha']) || made_by_run?(draft['head_sha']))
    end
    raise 'expected a regular draft description file' unless draft || (File.file?(body) && !File.symlink?(body) && File.size?(body))
    # From here on the change may be published and this gate cut off before it
    # says so: the next gate, abort or rework reads this (lib/run-publication.rb).
    update(RunRound::PUSHING.delete_prefix('bf.') => head)
    # One commit to the run's own branch: pushing it again changes nothing.
    GateRetry.repeat('forge', final: [ForgeConfigError, PushAuthError, PushRejected]) { push(head) }
    existing = !draft.nil?
    draft ||= forge('bf_forge_open_draft', @branch, title, verified_body(body), field('target'))
    raise 'forge returned an invalid draft link' unless draft['url'].to_s.match?(/\Ahttps?:\/\//) && draft['number'].is_a?(Integer)
    refresh_verification(draft['number'], existing ? receipts_dir : File.dirname(body)) if existing || draft['existing'] == true
    update('pr_url' => draft.fetch('url'), 'pr_number' => draft.fetch('number'), 'published_head' => head, 'phase' => 'draft',
           RunRound::PUSHING.delete_prefix('bf.') => '')
    command(*@bd, 'close', @run, '--reason', "Draft #{draft.fetch('url')}")
  end

  # An earlier attempt published this revision and recorded it, and was cut off
  # before it closed the run. Nothing is checked or pushed again.
  def close_recorded
    return false unless field('phase') == 'draft' && recorded_publication && checkout_at?(field('published_head'))
    command(*@bd, 'close', @run, '--reason', "Draft #{field('pr_url')}")
    true
  end

  def receipts_dir
    File.join(@city, '.gc/bulletfarm/receipts', @run).tap { |dir| FileUtils.mkdir_p(dir) }
  end

  def finish(role, file)
    # Only an attempt whose agent work passes the checks below leaves a
    # verified revision; an earlier attempt's no longer counts.
    update('verified_head' => '') unless @meta['bf.verified_head'].to_s.empty?
    receipt = JSON.parse(File.read(file))
    if @meta['bf.rework_generation']
      root = record(receipt.fetch('bead_id')).fetch('metadata').fetch('gc.root_bead_id')
      reject('receipt belongs to an earlier workflow') unless root == field('build_workflow')
    end
    reject('receipt checkout or branch does not match the run') unless receipt['worktree'] == @tree && receipt['branch'] == @branch
    problem = Verification.mapping_problem(receipt) do
      JSON.parse(command('/bin/bash', File.join(__dir__, 'profile.sh'), 'confirmed', @city, @name, @tree))
          .fetch('final_checks', {}).keys.map { |key| "final_checks.#{key}" }
    end
    reject(problem) if problem
    head = command('git', '-C', @tree, 'rev-parse', 'HEAD').strip
    verify_head(field('implementation_base'), 'run branch no longer contains its assigned base') if solo_works?
    verify_criteria(role, receipt)
    if role == 'solo'
      receipt.fetch('commits').each { |c| verify_head(c.fetch('sha'), 'reported Solo commit is missing') }
      # Recording clarifying questions or changed criteria moves the branch
      # too; that is not work.
      reject('Solo must implement the spec on the run branch') if
        [field('implementation_base'), @meta['bf.questions_commit'], @meta['bf.criteria_commit']].include?(head) && !implemented?(head)
      reject('the approved design was changed; a light rework keeps design.md, and a new design needs a full round') if
        light_rework? && !(File.file?(@design) && Digest::SHA256.file(@design).hexdigest == field('design_sha256'))
      # The criteria this work was checked against (lib/corrections.rb).
      update('solo_answers_revision' => answers_revision) if answers_revision.positive?
      if solo_tested?
        full_checks(head)
        update('solo_head' => head, 'solo_receipt' => file)
        update('phase' => 'testing')
        return
      end
      update('solo_head' => head, 'solo_receipt' => file)
    else
      reject('receipt head differs from run branch') unless receipt['head_sha'] == head
    end

    report_dir = File.dirname(file)
    if role == 'integrator'
      root = record(receipt.fetch('bead_id')).fetch('metadata').fetch('gc.root_bead_id')
      raise 'unexpected integration workflow' unless root == field('build_workflow')
      if crew_policy == 'specialists'
        lanes = JSON.parse(field('crew_workflows'))
        reject('missing specialist workflows') unless lanes.is_a?(Array) && !lanes.empty?
        lanes.each do |id|
          row = record(id)
          lane = row.fetch('metadata')
          # A unit that passed after `bulletfarm resume` leaves the workflow it
          # failed in failed; verify_units checks every unit itself.
          reject('a specialist workflow is not finished') unless
            lane['gc.var.run_id'] == @run && row['status'] == 'closed' &&
            %w[bulletfarm-crew bulletfarm-crew-tested].include?(lane['gc.formula_name'])
        end
      else
        drain = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--include-ephemeral',
          '--metadata-field', "gc.root_bead_id=#{root}", '--metadata-field', 'gc.kind=drain', '--json'))
        reject('the implementation drain did not pass') unless drain.length == 1 && drain.first.fetch('metadata')['gc.outcome'] == 'pass'
      end
      verify_units(receipt)
      reject('receipt target branch differs') unless receipt['base_branch'] == field('target')
      title = receipt.fetch('pr').fetch('title')
      body = File.join(report_dir, 'draft.md')
      reject('draft description is outside its assigned path') unless receipt.fetch('pr').fetch('body_path') == body
    else
      if role == 'tester'
        verify_head(field('solo_head'), 'tester revision does not contain the passing Solo revision')
        update('tester_receipt' => file)
      end
      solo = JSON.parse(File.read(field('solo_receipt')))
      title = @item.fetch('title')
      body = File.join(report_dir, 'direct-draft.md')
      lines = [solo.fetch('summary'), '', '## Acceptance checks', '']
      solo.fetch('acceptance').each { |a| lines << "- #{a.fetch('criterion')}: #{a.fetch('evidence')}" }
      if role == 'tester'
        lines += ['', '## Tester', '', receipt.fetch('summary')]
        receipt.fetch('acceptance').each { |a| lines << "- #{a.fetch('criterion')}: #{a.fetch('evidence')}" }
        receipt.fetch('manual_qa', []).each { |a| lines << "- On-demand Manual QA: #{a.fetch('criterion')} (#{a.fetch('reason')})" }
      end
      require 'tempfile'
      Tempfile.create('draft', report_dir) { |t| t.write(lines.join("\n") + "\n"); t.close; File.rename(t.path, body) }
    end
    # The agent work on this revision is verified. A publication that fails
    # from here on (a forge setting, the checks, the push) resumes with
    # `bulletfarm resume` on this revision without repeating that work.
    update('verified_head' => head, 'publish_title' => title, 'publish_body' => body)
    # Nothing is checked or pushed until the forge that receives the draft is
    # known to be usable: a setting is not repaired by running again.
    forge('bf_forge_config')
    full_checks(head, final: true)
    publish(title, body, head)
  end

  def current_step!
    step = record(ENV.fetch('GC_BEAD_ID')).fetch('metadata')
    raise 'publication attempt belongs to another workflow' unless
      step['bf.run_id'] == @run && step['gc.root_bead_id'] == field('build_workflow')
  end

  # What an update's result must be, whoever finished the merge: one committed
  # history holding the published revision and the target commit, with the
  # profile and the accepted design the merge left.
  def verify_update(head)
    reject('the merge of the target branch is not committed') if
      Open3.capture2e('git', '-C', @tree, 'rev-parse', '-q', '--verify', 'MERGE_HEAD').last.success?
    verify_head(field('update_base'), 'the merged branch lost the published revision')
    verify_head(field('update_target'), 'the merged branch does not contain the target commit')
    profile = File.join(@tree, '.bulletfarm/profile.toml')
    reject('.bulletfarm/profile.toml differs from the merged profile; restore it') unless
      File.file?(profile) && Digest::SHA256.file(profile).hexdigest == field('profile_sha256')
    reject("the run's accepted design was changed; restore design.md") unless field('flow') == 'direct' ||
      (File.file?(@design) && Digest::SHA256.file(@design).hexdigest == field('design_sha256'))
  end

  # The agent's step of an update: the committed merge is its evidence.
  def finish_merge
    current_step!
    update('verified_head' => '') unless @meta['bf.verified_head'].to_s.empty?
    head = command('git', '-C', @tree, 'rev-parse', 'HEAD').strip
    verify_update(head)
    reject('run branch must be clean') unless command('git', '-C', @tree, 'status', '--porcelain', '--untracked-files=all').empty?
    update('verified_head' => head)
    publish_update(head)
  end

  # A merged revision that fails its checks is not one to publish again:
  # `bulletfarm resume` then gives the merge to the agent, unless a person
  # commits a repair first.
  def publish_update(head)
    forge('bf_forge_config')
    begin
      full_checks(head, final: true)
    rescue GateRejected
      update('verified_head' => '', 'update_rejected_head' => head)
      raise
    end
    publish(@item.fetch('title', ''), '', head)
  end

  # The publication step `bulletfarm resume` and `bulletfarm update` cook:
  # publish the recorded revision through the same checks and push. Nothing an
  # agent did is repeated, and a moved branch is not that revision.
  def republish
    current_step!
    verified = @meta['bf.verified_head'].to_s
    reject('no verified revision is recorded for this run') if verified.empty?
    head = command('git', '-C', @tree, 'rev-parse', 'HEAD').strip
    reject("the run branch moved from its verified revision #{verified} to #{head}") unless head == verified
    if updating?
      verify_update(head)
      return publish_update(head)
    end
    body = field('publish_body')
    reject('the verified draft description is missing') unless File.file?(body) && !File.symlink?(body)
    forge('bf_forge_config')
    full_checks(head, final: true)
    publish(field('publish_title'), body, head)
  end

  # Stop this step for a person. gc reads the hard failure from the attempt
  # and fails the step once, with no further attempt (see GateOutput#run).
  def halt(reason)
    GateHalt.stop(@bd, ENV.fetch('GC_BEAD_ID'), reason)
  end

  # The gate's exit code: 0 published, 1 rejected or halted, 75 unavailable.
  def self.main(argv)
    city, name, rig, base, run, role, receipt = argv
    gate = new(city, name, rig, base, run)
    row = gate.record(run)
    return 0 if row['status'] == 'closed' && row.fetch('metadata')['bf.phase'] == 'draft'
    gate.with_run(flows: %w[full direct]) do
      next if gate.close_recorded
      case role
      when 'publisher' then gate.republish
      when 'resolver' then gate.finish_merge
      else gate.finish(role, receipt)
      end
    end
    0
  rescue GateRejected => e
    warn "final gate: #{e.message}"
    1
  rescue ForgeConfigError, PushAuthError, ForgeAuthError, FinalCheckSetting, MissingProgram => e
    reason = case e
             when MissingProgram then e.message
             when FinalCheckSetting then "final check setting: #{e.message}"
             when PushAuthError then "git push authentication: origin refused the rig's git credentials (#{e.message})"
             when ForgeAuthError then "forge authentication: #{e.message}"
             else "forge configuration: #{e.message}"
             end
    begin
      gate.halt(reason)
    rescue StandardError => mark
      warn "final gate unavailable: cannot stop the step for #{reason}: #{mark.message}"
      return 75
    end
    warn "final gate: #{reason}"
    warn 'final gate: no draft was opened and this step will not be retried. ' +
      (e.is_a?(MissingProgram) ? "Continue the run with bulletfarm resume #{run} once gates find it." :
      e.is_a?(FinalCheckSetting) ? 'Gates run with HOME set to the city, the PATH recorded in .gc/bulletfarm/gate-path and only TMPDIR, GC_* and BEADS_* ' \
        "from their environment; bulletfarm preflight checks each final check's prerequisites the way this gate runs " \
        "them. Make them available, then continue the run with bulletfarm resume #{run}: it publishes the verified " \
        'revision and no agent works again.' :
      e.is_a?(ForgeConfigError) ? "Fix the setting, then continue the run with bulletfarm resume #{run}." :
        'Gas City runs this gate with HOME set to the city and no terminal: git reads only the rig\'s own ' \
        'configuration and no keychain login, and the forge CLI finds its login through rig.<name>.forgeConfigDir ' \
        "or a token in #{File.join(city, '.gc/bulletfarm/forge.env')}. Give the gate credentials it can read " \
        '(bulletfarm preflight checks the forge login and the push the way this gate runs them, and names the ' \
        "commands), then continue the run with bulletfarm resume #{run}: it publishes the verified revision and " \
        'no agent works again.')
    1
  rescue StandardError => e
    warn "final gate unavailable: #{e.message}"
    75
  end
end

exit RunGate.main(ARGV) if $PROGRAM_NAME == __FILE__
