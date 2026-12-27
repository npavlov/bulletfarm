require 'json'
require 'tmpdir'
require_relative 'gate-halt'

class DesignRevisionRequested < StandardError; end

module PipelinePlan
  def queue_architect
    generation = field('plan_generation').to_s
    raise 'invalid planning generation' unless generation.match?(/\A[1-9][0-9]*\z/)
    id = "#{@run}-plan-#{generation}"
    receipts = File.join(@city, '.gc/bulletfarm/receipts', @run)
    FileUtils.mkdir_p(receipts)
    attrs = {'bf.run_id' => @run, 'bf.mode' => field('mode'), 'bf.worktree' => @tree,
             'bf.spec_dir' => @spec, 'bf.receipt_dir' => receipts, 'bf.city' => @city, 'bf.rig' => @name,
             'bf.rig_dir' => @rig, 'bf.worktree_base' => @base, 'bf.plan_generation' => generation,
             'bf.replan_note' => @meta.fetch('bf.replan_note', '')}
    policy = crew_policy
    if policy == 'specialists'
      attrs['bf.crew_policy'] = policy
    else
      attrs['bf.max_hands'] = field('max_hands')
    end
    rows = JSON.parse(command(*@bd, 'list', '--all', '--id', id, '--json'))
    if rows.empty?
      command(*@bd, 'create', "Design #{@run}, revision #{generation}", '--id', id, '--silent',
              '--metadata', JSON.generate(attrs))
    elsif attrs.any? { |k, v| rows.first.fetch('metadata', {})[k] != v }
      raise 'existing planning assignment has different metadata'
    end
    # Recover after cook completed but the final status update was interrupted.
    roots = record(id).fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected planning dependencies' if roots.size > 1
    if roots.empty?
      gate = command('/bin/bash', File.join(__dir__, 'design-gate.sh'), 'install',
                     @city, @name, @rig, @base, @run, generation).strip
      # Clarifying questions are asked once, before the first design.
      clarify = clarify_vars(generation == '1' && !@meta['bf.rework_generation'])
      outcome = JSON.parse(command(*@gc, 'formula', 'cook', 'bulletfarm-plan', '--attach', id,
        '--var', "architect=#{@name}/bulletfarm.architect", '--var', "run_id=#{@run}",
        '--var', "assignment=#{id}", '--var', "plan_gate=#{gate}",
        *clarify.flat_map { |k, v| ['--var', "#{k}=#{v}"] }, '--json'))
      root = outcome.fetch('root_id')
    else
      root = roots.first.fetch('id')
      raise 'unexpected planning workflow' unless record(root).fetch('metadata')['gc.formula_name'] == 'bulletfarm-plan'
    end
    update('plan_assignment' => id, 'plan_workflow' => root, 'phase' => 'planning',
           'review_assignment' => '', 'review_workflow' => '', 'review_design_sha256' => '',
           'design_reviewed_sha256' => '')
    state
  end

  # resume: the operator's resume round after a failed review workflow, which
  # gets a fresh assignment for the same revision.
  def queue_design_review(resume: nil)
    generation = field('plan_generation').to_s
    snapshot = inspect_design
    digest = snapshot.fetch('sha256')
    # The full digest makes retries idempotent and gives every edited revision
    # its own assignment, even when a person edits without a new Architect run.
    id = "#{@run}-review-#{generation}-#{digest}"
    id += "-resume-#{resume}" if resume
    attrs = {'bf.run_id' => @run, 'bf.mode' => field('mode'), 'bf.worktree' => @tree,
             'bf.spec_dir' => @spec, 'bf.receipt_dir' => File.join(@city, '.gc/bulletfarm/receipts', @run),
             'bf.city' => @city, 'bf.rig' => @name, 'bf.rig_dir' => @rig, 'bf.worktree_base' => @base,
             'bf.plan_generation' => generation,
             'bf.plan_assignment' => @meta.fetch('bf.plan_assignment', "#{@run}-plan-#{generation}"),
             'bf.design_sha256' => digest}
    keep_reviewed_design(digest)
    rows = JSON.parse(command(*@bd, 'list', '--all', '--id', id, '--json'))
    if rows.empty?
      command(*@bd, 'create', "Review design #{@run}, revision #{generation}", '--id', id, '--silent',
              '--metadata', JSON.generate(attrs.merge(previous_review(digest))))
    elsif attrs.any? { |k, v| rows.first.fetch('metadata', {})[k] != v }
      raise 'existing design review assignment has different metadata'
    end
    roots = record(id).fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected design review dependencies' if roots.size > 1
    if roots.empty?
      gate = command('/bin/bash', File.join(__dir__, 'review-gate.sh'), 'install',
                     @city, @name, @rig, @base, @run, id).strip
      outcome = JSON.parse(command(*@gc, 'formula', 'cook', 'bulletfarm-design-review', '--attach', id,
        '--var', "reviewer=#{@name}/bulletfarm.design-reviewer", '--var', "run_id=#{@run}",
        '--var', "assignment=#{id}", '--var', "review_gate=#{gate}", '--json'))
      root = outcome.fetch('root_id')
    else
      root = roots.first.fetch('id')
      raise 'unexpected design review workflow' unless record(root).fetch('metadata')['gc.formula_name'] == 'bulletfarm-design-review'
    end
    raise 'design changed while review was being queued' unless inspect_design.fetch('sha256') == digest
    update('review_assignment' => id, 'review_workflow' => root, 'review_design_sha256' => digest,
           'design_reviewed_sha256' => '', 'design_review_verdict' => '', 'phase' => 'reviewing')
    state
  end

  # Every revision given to review stays beside the run's receipts, so the next
  # review can compare its own with it: design.md is replaced, not committed.
  def reviewed_design(digest)
    File.join(@city, '.gc/bulletfarm/receipts', @run, 'designs', "#{digest}.md")
  end

  def keep_reviewed_design(digest)
    path = reviewed_design(digest)
    return if File.file?(path)
    bytes = File.binread(@design)
    raise 'design changed while review was being queued' unless Digest::SHA256.hexdigest(bytes) == digest
    FileUtils.mkdir_p(File.dirname(path), mode: 0700)
    File.binwrite("#{path}.tmp", bytes)
    File.rename("#{path}.tmp", path)
  end

  # What the assignment says about the last review that reached a verdict. The
  # reviewer may start from it only while everything else it judged the design
  # against is the same: the spec, the answers, the rules and the code. Without
  # bf.previous_review the review is a complete one.
  def previous_review(digest)
    basis = review_basis
    attrs = {'bf.review_basis' => basis}
    path = @meta['bf.design_review_receipt'].to_s
    return attrs unless !basis.empty? && @meta['bf.design_review_basis'].to_s == basis && File.file?(path)
    receipt = JSON.parse(File.read(path))
    reviewed = receipt['design_sha256'].to_s
    before = reviewed_design(reviewed)
    return attrs unless reviewed.match?(/\A[0-9a-f]{64}\z/) && reviewed != digest && File.file?(before) &&
      Digest::SHA256.file(before).hexdigest == reviewed
    attrs.merge('bf.previous_review' => path, 'bf.previous_design' => before)
  rescue JSON::ParserError
    attrs
  end

  # The run worktree without design.md, as a git tree id: a copy of the index
  # leaves what is staged there alone. Empty when git cannot tell.
  def review_basis
    git = ['git', '-C', @tree]
    Dir.mktmpdir('bf-review-basis') do |dir|
      index = File.join(dir, 'index')
      own = File.expand_path(command(*git, 'rev-parse', '--git-path', 'index').strip, @tree)
      FileUtils.cp(own, index) if File.file?(own)
      env = {'GIT_INDEX_FILE' => index}
      command(env, *git, 'add', '-A')
      command(env, *git, '--literal-pathspecs', 'rm', '-q', '--cached', '--ignore-unmatch', '--', @design.delete_prefix(@tree + '/'))
      command(env, *git, 'write-tree').strip
    end
  rescue RuntimeError, SystemCallError
    ''
  end

  def send_back(note)
    raise 'expected manual mode' unless field('mode') == 'manual'
    note = 'Revise the current design.' if note.nil? || note.strip.empty?
    if field('phase') == 'awaiting_approval'
      update('replan_note' => note, 'plan_generation' => Integer(field('plan_generation')) + 1,
             'design_reviewed_sha256' => '', 'phase' => 'replanning')
    elsif @meta['bf.replan_note'] == note && field('phase') == 'planning'
      return state
    elsif field('phase') != 'replanning' || @meta['bf.replan_note'] != note
      raise 'run is not awaiting approval'
    end
    queue_architect
  end

  def verify_planning(generation, receipt_path)
    raise 'stale planning assignment' unless field('plan_generation').to_s == generation
    receipt = JSON.parse(File.read(receipt_path))
    snapshot = inspect_design
    ids = snapshot.fetch('plan').fetch('units').map { |u| u.fetch('id') }
    expected = {'mode' => field('mode'), 'design_path' => @design, 'spec_dir' => @spec,
                'design_sha256' => snapshot.fetch('sha256'), 'unit_ids' => ids,
                'single_agent' => ids.size == 1, 'replanned' => generation != '1'}
    expected.each { |key, value| raise "receipt #{key} disagrees with the design" unless receipt[key] == value }
    raise 'the Architect must leave dispatch to the reviewed design gate' unless receipt['dispatch'].nil?
    # Decided under the run's lock, so a correction is either refused here to the
    # Architect or recorded after this design was handed to its review.
    problem = unfollowed(receipt)
    raise problem if problem
    update('design_answers_revision' => answers_revision) if answers_revision.positive?
    queue_design_review
  end

  def verify_review(assignment, receipt_path)
    raise 'stale design review assignment' unless field('review_assignment') == assignment
    assigned = record(assignment).fetch('metadata')
    generation = field('plan_generation').to_s
    raise 'review assignment belongs to another run or generation' unless
      assigned['bf.run_id'] == @run && assigned['bf.plan_generation'].to_s == generation &&
      assigned['bf.design_sha256'] == field('review_design_sha256')
    receipt = JSON.parse(File.read(receipt_path))
    snapshot = inspect_design
    units = snapshot.fetch('plan').fetch('units')
    ids = units.map { |u| u.fetch('id') }
    expected = {'mode' => field('mode'), 'design_path' => @design, 'spec_dir' => @spec,
                'design_sha256' => snapshot.fetch('sha256'), 'plan_generation' => generation.to_i,
                'unit_ids' => ids}
    expected.each { |key, value| raise "review receipt #{key} disagrees with the assigned design" unless receipt[key] == value }
    raise 'review verdict differs from the assigned revision' unless snapshot.fetch('sha256') == assigned['bf.design_sha256']
    raise 'completed design review requires a verdict' unless receipt['status'] == 'done' && %w[pass revise].include?(receipt['verdict'])

    # A correction recorded while this review ran goes to the Architect with the
    # review's findings, in one revision. Without findings it goes alone: the
    # reviewed design does not follow it.
    corrected = field('phase') == 'reviewing' && corrections_pending?
    if receipt['verdict'] == 'revise' || corrected
      raise 'a returned design is already superseded' unless field('phase') == 'reviewing'
      findings = receipt.fetch('findings')
      raise 'revision requires material findings' unless findings.is_a?(Array) && (corrected || !findings.empty?)
      findings.each do |finding|
        raise 'finding names an unknown unit' if finding['unit_id'] && !ids.include?(finding['unit_id'])
        raise 'finding must include a concrete required change' unless finding['required_change'].is_a?(String) && !finding['required_change'].strip.empty?
      end
      summary = receipt.fetch('summary')
      summary = "The operator corrected what the design starts from while it was reviewed. The review itself passed: #{summary}" if receipt['verdict'] == 'pass'
      reason = ([summary] + findings.map do |finding|
        location = finding['unit_id'] || finding['criterion'] || finding.fetch('area')
        "#{location}: #{finding.fetch('defect')} Required change: #{finding.fetch('required_change')}"
      end + (corrected ? correction_lines(design_answers_revision) : [])).join("\n")
      # A material revision belongs to a new Architect generation, not another
      # review attempt against the rejected bytes. Halt the step before the
      # Architect's work is queued: that can outlast the gate's timeout, and
      # gc would then start another review (lib/gate-halt.rb).
      halted = "Design revision requested: #{summary}"
      control = GateHalt.stop(@bd, receipt.fetch('bead_id'), halted, settle: false)
      command(*@bd, 'update', control, '--set-metadata', 'gc.failure_class=hard', '--set-metadata', 'gc.outcome=fail',
              '--set-metadata', "gc.failure_reason=#{halted}") if control
      update('design_review_reason' => reason, 'design_review_verdict' => 'revise',
             'design_review_summary' => summary, 'design_review_receipt' => receipt_path,
             'design_review_basis' => assigned['bf.review_basis'],
             'replan_note' => reason, 'plan_generation' => generation.to_i + 1, 'phase' => 'replanning')
      queue_architect
      raise DesignRevisionRequested, reason
    end

    digest = snapshot.fetch('sha256')
    update('design_reviewed_sha256' => digest, 'design_review_verdict' => 'pass',
           'design_review_summary' => receipt.fetch('summary'), 'design_review_receipt' => receipt_path,
           'design_review_basis' => assigned['bf.review_basis'])
    if field('mode') == 'manual'
      if field('phase') == 'reviewing'
        inspect_design
        update('approval_id' => gate, 'phase' => 'awaiting_approval')
      elsif !%w[awaiting_approval approved implementing].include?(field('phase'))
        raise 'passing review cannot release the current run phase'
      end
      return state
    end

    accept_design if field('phase') == 'reviewing'
    start_units if field('phase') == 'approved'
    raise 'passing automatic review did not release implementation' unless field('phase') == 'implementing' && field('design_sha256') == digest
    verdict = "#{@run}-design-pass-#{generation}"
    item = record(verdict)
    raise 'unexpected design verdict' unless item.fetch('metadata')['bf.design_sha256'] == digest
    command(*@bd, 'close', verdict, '--reason', 'Independent review and accepted design verified') unless item['status'] == 'closed'
    state
  end
end
