require 'json'
require 'pathname'
require_relative 'criteria'

module PipelineBuild
  def start_units
    return release_crew if field('phase') == 'implementing'
    raise 'no accepted design' unless field('phase') == 'approved'
    snapshot = inspect_design
    raise 'restore the accepted design before retrying dispatch' unless snapshot.fetch('sha256') == field('design_sha256')
    selected = JSON.parse(@meta.fetch('bf.rework_units', '[]'))
    round = @meta['bf.rework_generation']
    scope = round ? "#{@run}-rw-#{round}" : @run
    # A rework that changes a criterion records it on the run branch first.
    recorded = @meta['bf.criteria_commit'].to_s
    revision = selected.empty? ? field('design_commit') : recorded.empty? ? field('rework_base') : recorded
    changes = Criteria.changes(@meta)
    raise 'run branch moved before unit dispatch' unless command('git', '-C', @tree, 'rev-parse', 'HEAD').strip == revision
    report = File.join(@city, '.gc/bulletfarm/receipts', @run)
    FileUtils.mkdir_p(report)
    units = snapshot.fetch('plan').fetch('units')
    if !selected.empty?
      units = units.select { |u| selected.include?(u.fetch('id')) }.map { |u| u.merge('needs'=>u.fetch('needs') & selected) }
      raise 'selected unit no longer exists in the accepted design' unless units.size == selected.size
    end
    testing = @meta.fetch('bf.tester', 'true').to_s == 'true'
    formula = testing ? 'bulletfarm-build-tested' : 'bulletfarm-build'
    members = {}
    specialist = crew_policy == 'specialists'
    prerequisites = specialist ? units.map { |u| u.fetch('id') } : units.flat_map { |u| u.fetch('needs') }.uniq
    units.each do |u|
      unit = u.fetch('id')
      id = "#{scope}-unit-#{unit}"
      rows = JSON.parse(command(*@bd, 'list', '--all', '--id', id, '--json'))
      tree = command('/bin/bash', '-c', '. "$1/worktree.sh"; bf_worktree_unit "$2" "$3" "$4" "$5"',
                     'create-unit-worktree', __dir__, @rig, @base, @run, unit).strip
      if round
        # Old unit worktrees are already integrated. Fast-forward clean ones
        # without rewriting earlier commits or displacing local changes.
        raise "unit #{unit} has local changes" unless command('git','-C',tree,'status','--porcelain','--untracked-files=all').empty?
        if rows.empty?
          raise "unit #{unit} has commits outside the published base" unless system('git','-C',tree,'merge-base','--is-ancestor','HEAD',revision)
          command('git','-C',tree,'merge','--ff-only',revision)
        end
      end
      acceptance = (u.fetch('acceptance') + u.fetch('security_acceptance', [])).map { |text| Criteria.current(changes, text) }
      attrs = {'bf.run_id' => @run, 'bf.unit_id' => unit, 'bf.base_commit' => revision,
               'bf.unit_paths' => JSON.generate(snapshot.fetch('files').fetch(unit)),
               'bf.worktree' => tree, 'bf.branch' => "bulletfarm/unit-#{@run}/#{unit}",
               'bf.spec_dir' => File.expand_path(Pathname.new(@spec).relative_path_from(Pathname.new(@tree)).to_s, tree),
               'bf.receipt_dir' => report, 'bf.tester' => (specialist ? u.fetch('tester') : testing).to_s,
               'bf.unit_acceptance' => JSON.generate(acceptance),
               'bf.unit_needs' => JSON.generate(u.fetch('needs'))}
      attrs['bf.security_acceptance'] = JSON.generate(u.fetch('security_acceptance').map { |text| Criteria.current(changes, text) }) if u.key?('security_acceptance')
      if specialist
        attrs['bf.implementation_role'] = u.fetch('role')
        attrs['bf.tier'] = 'standard'
        attrs['gc.work_dir'] = tree
      end
      attrs.merge!('bf.rework_generation'=>round.to_s,'bf.rework_note'=>field('rework_note')) if round
      attrs['bf.success_gate'] = "#{scope}-pass-#{unit}" if prerequisites.include?(unit)
      # Held until the verified heads of its needs are in its branch (lib/unit-needs.rb).
      attrs['bf.ready_gate'] = "#{scope}-ready-#{unit}" unless u.fetch('needs').empty?
      if rows.empty?
        command(*@bd, 'create', u.fetch('title'), '--id', id, '--silent',
                '--description', acceptance.join("\n"), '--metadata', JSON.generate(attrs))
      # bf.tier records the role's tier when the bead was created, for
      # attribution; it is not part of the assignment. A unit created before
      # the role's tier changed keeps its recorded tier.
      elsif attrs.any? { |k, v| k != 'bf.tier' && rows.first.fetch('metadata', {})[k] != v }
        raise "existing bead #{id} has a different assignment"
      end
      members[unit] = id
    end
    if specialist
      start = "#{scope}-crew-ready"
      old = JSON.parse(command(*@bd, 'list', '--all', '--id', start, '--json'))
      if old.empty?
        command(*@bd, 'create', "Assemble specialist assignments for #{scope}", '--id', start, '--silent',
          '--metadata', JSON.generate('bf.run_id'=>@run, 'bf.crew_scope'=>scope))
      elsif old.first.fetch('metadata')['bf.crew_scope'] != scope
        raise 'specialist handoff belongs to a different generation'
      end
      members.each_value { |id| command(*@bd, 'dep', 'add', id, start) }
    end
    # gc projects edges inside a drain onto workflow roots. Those roots
    # close on failure too. A same-store blocker outside the unit convoy
    # is projected literally onto each dependent step; only a pass closes it.
    automatic_gate = selected.empty? && @meta['bf.mode'] == 'automatic'
    if automatic_gate
      verdict = "#{@run}-design-pass-#{field('plan_generation')}"
      old = JSON.parse(command(*@bd, 'list', '--all', '--id', verdict, '--json'))
      if old.empty?
        command(*@bd, 'create', "Verified design for #{@run}", '--id', verdict, '--silent',
          '--metadata', JSON.generate('bf.run_id' => @run, 'bf.design_sha256' => field('design_sha256')))
      elsif old.first.fetch('metadata', {})['bf.design_sha256'] != field('design_sha256')
        raise 'existing design verdict belongs to a different revision'
      end
      members.each_value { |id| command(*@bd, 'dep', 'add', id, verdict) }
    end
    prerequisites.each do |unit|
      unit_marker("#{scope}-pass-#{unit}", "Passing gate for #{@run} / #{unit}", 'bf.success_for', members.fetch(unit))
    end
    units.each do |u|
      u.fetch('needs').each do |need|
        command(*@bd, 'dep', 'add', members.fetch(u.fetch('id')), members.fetch(need))
        command(*@bd, 'dep', 'add', members.fetch(u.fetch('id')), "#{scope}-pass-#{need}")
      end
      next if u.fetch('needs').empty?
      ready = unit_marker("#{scope}-ready-#{u.fetch('id')}", "Prepared branch for #{@run} / #{u.fetch('id')}", 'bf.ready_for', members.fetch(u.fetch('id')))
      command(*@bd, 'dep', 'add', members.fetch(u.fetch('id')), ready)
    end

    title = "Units for #{@run}"
    title += ", rework #{round}" if round
    convoy = unit_convoy(title, members.values, owned: !specialist)

    gate = command('/bin/bash', File.join(__dir__, 'unit-gate.sh'), 'install', @city, @name, @rig, @base).strip
    final_gate = command('/bin/bash', File.join(__dir__, 'final-gate.sh'), 'install',
                         @city, @name, @rig, @base, @run, 'integrator').strip
    vars = {'parking' => "#{@name}/bulletfarm.unit-root", 'implementer' => "#{@name}/bulletfarm.implementer",
            'unit_gate' => gate, 'integrator' => "#{@name}/bulletfarm.integrator", 'integrate_gate' => final_gate,
            'run_id' => @run, 'worktree' => @tree, 'spec_dir' => @spec, 'receipt_dir' => report}
    tester_needed = specialist ? units.any? { |u| u.fetch('tester') } : testing
    if tester_needed
      vars['tester'] = "#{@name}/bulletfarm.tester"
      vars['tester_gate'] = command('/bin/bash', File.join(__dir__, 'unit-gate.sh'), 'install-tester',
                                    @city, @name, @rig, @base).strip
    end
    if specialist
      root, lanes = start_specialists(units, members, scope, convoy, vars)
    else
      root = attach_build(convoy, formula, vars)
    end
    attrs = {'unit_convoy' => convoy, 'build_workflow' => root, 'phase' => 'implementing'}
    attrs.merge!('crew_start'=>start, 'crew_workflows'=>JSON.generate(lanes)) if specialist
    update(attrs)
    release_crew
  end

  # A bead outside the unit convoy that holds unit workflows until a gate closes it.
  def unit_marker(id, title, owner, member)
    old = JSON.parse(command(*@bd, 'list', '--all', '--id', id, '--json'))
    if old.empty?
      command(*@bd, 'create', title, '--id', id, '--silent',
        '--metadata', JSON.generate('bf.run_id' => @run, owner => member))
    elsif old.first.fetch('metadata', {})[owner] != member
      raise "existing marker #{id} belongs to another unit"
    end
    id
  end

  # The run records the complete graph before specialist sessions can claim it.
  # A retry between the metadata write and gate release resumes this same handoff.
  def release_crew
    if (gate = @meta['bf.crew_start'])
      row = record(gate)
      raise 'specialist handoff belongs to another run' unless row.fetch('metadata')['bf.run_id'] == @run
      command(*@bd, 'close', gate, '--reason', 'The approved specialist graph is ready') unless row['status'] == 'closed'
    end
    state
  end

  def unit_convoy(title, ids, owned: false)
    matches = JSON.parse(command(*@bd, 'list', '--all', '--type', 'convoy', '--title', title, '--limit', '0', '--json'))
    matching = matches.select { |row| row['title'] == title }
    raise "ambiguous unit convoy for #{title}" if matching.size > 1
    if matching.empty?
      flags = owned ? ['--owned'] : []
      return JSON.parse(command(*@gc, 'convoy', 'create', title, *ids, *flags, '--json')).fetch('convoy_id')
    end
    convoy = matching.first.fetch('id')
    tracked = record(convoy).fetch('dependencies', []).select { |d| d['dependency_type'] == 'tracks' }.map { |d| d['id'] }
    raise 'existing convoy does not track exactly the assigned units' unless tracked.sort == ids.sort
    convoy
  end

  def attach_build(convoy, formula, vars)
    # cook --attach records a blocks edge to its workflow root. Inspect it
    # first so a retry after a successful cook reuses even a completed root.
    attached = record(convoy).fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected build convoy dependencies' if attached.length > 1
    if attached.empty?
      result = JSON.parse(command(*@gc, 'formula', 'cook', formula, '--attach', convoy,
        *vars.flat_map { |k, v| ['--var', "#{k}=#{v}"] }, '--json'))
      result.fetch('root_id')
    else
      item = record(attached.first.fetch('id'))
      raise 'unexpected build attachment' unless item.fetch('metadata')['gc.input_convoy_id'] == convoy &&
        item.fetch('metadata')['gc.formula_name'] == formula
      item.fetch('id')
    end
  end

  def start_specialists(units, members, scope, convoy, vars)
    # Each native drain uses a single recipe and propagates its role to every
    # child. Keep the same assigned unit beads in the all-unit and lane convoys.
    lanes = []
    units.group_by { |u| [u.fetch('role'), u.fetch('tester')] }.each do |(role, tested), group|
      group.each_slice(100).with_index do |batch, i|
        title = "Crew for #{scope}: #{role}, #{tested ? 'tested' : 'untested'}, #{i + 1}"
        lane = unit_convoy(title, batch.map { |u| members.fetch(u.fetch('id')) })
        command(*@bd, 'update', lane, '--set-metadata', "bf.run_id=#{@run}")
        args = vars.slice('parking', 'unit_gate', 'run_id').merge('implementer' => "#{@name}/bulletfarm.#{role}")
        args.merge!(vars.slice('tester', 'tester_gate')) if tested
        lanes << attach_build(lane, tested ? 'bulletfarm-crew-tested' : 'bulletfarm-crew', args)
      end
    end

    root = attach_build(convoy, 'bulletfarm-integrate', vars.slice(
      'parking', 'run_id', 'worktree', 'spec_dir', 'receipt_dir', 'integrator', 'integrate_gate'))
    # The parked handoff holds the native integration entry while its graph is
    # being assembled. Once wired, gc owns readiness, including across retries.
    rows = JSON.parse(command(*@bd, 'list', '--all', '--include-ephemeral', '--limit', '0',
      '--metadata-field', "gc.root_bead_id=#{root}", '--json'))
    hold = rows.find { |r| r.fetch('metadata')['gc.step_id'] == 'bulletfarm-integrate.handoff' }
    raise 'missing integration handoff' unless hold
    return [root, lanes] if hold.fetch('status') == 'closed'
    entries = rows.select { |r| r.fetch('metadata')['gc.step_id'] == 'integrate' }
    raise 'missing native integration gate' unless entries.any? { |r| r.fetch('metadata')['gc.kind'] == 'ralph' }
    blockers = lanes + units.map { |u| "#{scope}-pass-#{u.fetch('id')}" }
    entries.each do |entry|
      blockers.each { |id| command(*@bd, 'dep', 'add', entry.fetch('id'), id) }
    end
    command(*@bd, 'close', hold.fetch('id'), '--reason', 'Integration waits for every assigned specialist unit')
    [root, lanes]
  end
end
