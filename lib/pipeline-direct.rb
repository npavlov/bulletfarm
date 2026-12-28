# Solo on the run branch: a direct run, and a light rework of a full one.
module PipelineDirect
  # resume: the operator's resume round after a failed Solo step, which gets a
  # fresh assignment and asks no clarifying questions again. handoff: a parked
  # step holds Solo's until resume has handed the committed work over; the run
  # then names the workflow in bf.resume_release while that is still to be done.
  def queue_direct(resume: nil, handoff: false)
    receipt_dir = File.join(@city, '.gc/bulletfarm/receipts', @run)
    FileUtils.mkdir_p(receipt_dir)
    id = "#{@run}-direct"
    id += "-rw-#{field('rework_generation')}" if @meta['bf.rework_generation']
    id += "-resume-#{resume}" if resume
    rows = JSON.parse(command(*@bd, 'list', '--all', '--id', id, '--json'))
    if rows.empty?
      command(*@bd, 'create', "Implement #{@run}", '--id', id, '--silent',
        '--metadata', JSON.generate('bf.run_id' => @run, 'bf.flow' => 'direct'))
    elsif rows.first.fetch('metadata')['bf.run_id'] != @run
      raise 'existing direct assignment belongs to another run'
    end
    tested = solo_tested?
    formula = tested ? 'bulletfarm-direct-tested' : 'bulletfarm-direct'
    vars = {'run_id' => @run, 'worktree' => @tree, 'spec_dir' => @spec, 'receipt_dir' => receipt_dir}
    roles = tested ? %w[solo tester] : ['solo']
    roles.each do |role|
      vars[role] = "#{@name}/bulletfarm.#{role}"
      vars["#{role}_gate"] = command('/bin/bash', File.join(__dir__, 'final-gate.sh'),
        'install', @city, @name, @rig, @base, @run, role).strip
    end
    # Clarifying questions are asked once, before the first build.
    vars.merge!(clarify_vars(!@meta['bf.rework_generation'] && !resume))
    vars['handoff'] = 'yes' if handoff
    edges = record(id).fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected direct workflow dependencies' if edges.length > 1
    if edges.empty?
      root = JSON.parse(command(*@gc, 'formula', 'cook', formula, '--attach', id,
        *vars.flat_map { |k, v| ['--var', "#{k}=#{v}"] }, '--json')).fetch('root_id')
    else
      root = edges.first.fetch('id')
      raise 'unexpected direct workflow attachment' unless record(root).fetch('metadata')['gc.formula_name'] == formula
    end
    attrs = {'phase' => 'implementing', 'build_workflow' => root}
    attrs['resume_release'] = root if handoff
    update(attrs)
    state
  end
end
