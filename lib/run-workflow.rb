require_relative 'design-flow'

# The workflows a verb cooks to finish a run whose agents already worked:
# `bulletfarm resume` after a failed step and `bulletfarm update` after a merge
# of the target branch. Each is attached to a durable record of its round, so
# a retry after an interruption reuses both.
module RunWorkflow
  def rows(*filters)
    JSON.parse(command(*@bd, 'list', '--all', '--include-ephemeral', '--limit', '0', *filters, '--json'))
  end

  def receipts
    File.join(@city, '.gc/bulletfarm/receipts', @run).tap { |dir| FileUtils.mkdir_p(dir) }
  end

  def install_gate(role)
    command('/bin/bash', File.join(__dir__, 'final-gate.sh'), 'install', @city, @name, @rig, @base, @run, role).strip
  end

  # The workflow already attached to a record, or nil.
  def attached(source)
    edges = record(source).fetch('dependencies', []).select { |d| d['dependency_type'] == 'blocks' }
    raise 'unexpected workflow dependencies' if edges.length > 1
    edges.first && edges.first.fetch('id')
  end

  def cook(source, formula, vars)
    root = attached(source)
    return JSON.parse(command(*@gc, 'formula', 'cook', formula, '--attach', source,
      *vars.flat_map { |k, v| ['--var', "#{k}=#{v}"] }, '--json')).fetch('root_id') unless root
    raise 'unexpected workflow on this record' unless record(root).fetch('metadata')['gc.formula_name'] == formula
    root
  end

  # The publication gate alone, for the revision in bf.verified_head. No agent
  # claims its parked step: release_publication closes it once the run records
  # this workflow as its current one, which the gate requires.
  def cook_publication(source)
    cook(source, 'bulletfarm-publish', 'parking' => "#{@name}/bulletfarm.unit-root", 'run_id' => @run,
         'publish_gate' => install_gate('publisher'))
  end

  def release_publication(root, reason)
    step = rows('--metadata-field', "gc.root_bead_id=#{root}").find do |row|
      m = row.fetch('metadata', {}) || {}
      m['gc.kind'].to_s.empty? && m['bf.role'] == 'publisher' && m['gc.attempt'].to_s == '1'
    end
    raise 'the publication workflow has no publication step' unless step
    command(*@bd, 'close', step.fetch('id'), '--reason', reason) unless step['status'] == 'closed'
  end

  # An agent finishes the merge of the target branch: the Integrator of a full
  # run, Solo of a direct one.
  def cook_merge(source, published, target)
    cook(source, 'bulletfarm-update',
         'resolver' => "#{@name}/bulletfarm.#{field('flow') == 'direct' ? 'solo' : 'integrator'}",
         'resolve_gate' => install_gate('resolver'), 'run_id' => @run, 'worktree' => @tree, 'spec_dir' => @spec,
         'receipt_dir' => receipts, 'published' => published, 'target' => target)
  end
end
