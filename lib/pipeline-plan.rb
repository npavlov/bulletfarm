require 'json'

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
      outcome = JSON.parse(command(*@gc, 'formula', 'cook', 'bulletfarm-plan', '--attach', id,
        '--var', "architect=#{@name}/bulletfarm.architect", '--var', "run_id=#{@run}",
        '--var', "assignment=#{id}", '--var', "plan_gate=#{gate}", '--json'))
      root = outcome.fetch('root_id')
    else
      root = roots.first.fetch('id')
      raise 'unexpected planning workflow' unless record(root).fetch('metadata')['gc.formula_name'] == 'bulletfarm-plan'
    end
    update('plan_assignment' => id, 'plan_workflow' => root, 'phase' => 'planning')
    state
  end

  def send_back(note)
    raise 'expected manual mode' unless field('mode') == 'manual'
    raise 'send-back needs a nonempty note' unless note && !note.strip.empty?
    if field('phase') == 'awaiting_approval'
      update('replan_note' => note, 'plan_generation' => Integer(field('plan_generation')) + 1, 'phase' => 'replanning')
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
    if field('mode') == 'manual'
      raise 'manual design must wait for approval' unless receipt['dispatch'].nil?
      submit(generation)
    else
      actual = {'convoy_id' => field('unit_convoy'), 'workflow_id' => field('build_workflow')}
      raise 'receipt dispatch does not match the implementation' unless receipt['dispatch'] == actual &&
        field('phase') == 'implementing' && field('design_sha256') == snapshot.fetch('sha256')
      verdict = "#{@run}-design-pass-#{generation}"
      item = record(verdict)
      raise 'unexpected design verdict' unless item.fetch('metadata')['bf.design_sha256'] == snapshot.fetch('sha256')
      command(*@bd, 'close', verdict, '--reason', 'Architect receipt and accepted design verified') unless item['status'] == 'closed'
      state
    end
  end
end
