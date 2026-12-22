require_relative 'design-flow'
require_relative 'unit-failure'

# A unit starts from the verified code of the units it needs. Its worktree is
# created with the run's, so once a needed unit has passed, that unit's gate
# brings the verified heads into the dependent's branch and closes the
# dependent's ready marker, which holds its agent. The dependent's recorded
# base commit moves to the result: what comes after it is the unit's own work.
#
#   ruby unit-needs.rb release CITY RIG_NAME RIG WORKTREE_BASE RUN MEMBER
#
# runs in the gate of MEMBER, with its verified head recorded and its own
# success marker still open: no dependent can have started. Units that cannot
# be prepared, such as one needing two units that conflict, stop for a person;
# MEMBER passed all the same.
module UnitNeeds
  class Conflict < StandardError; end

  # The assignments of one planning or rework round, by unit id.
  def unit_round(member)
    rows = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--metadata-field', "bf.run_id=#{@run}", '--json'))
    units = rows.select { |r| (r['metadata'] || {})['bf.unit_paths'] }
    own = units.find { |r| r['id'] == member } || raise("unit #{member} has no assignment in run #{@run}")
    epoch = own.fetch('metadata')['bf.rework_generation']
    units.select { |r| r.fetch('metadata')['bf.rework_generation'] == epoch }.to_h { |r| [r.fetch('metadata').fetch('bf.unit_id'), r] }
  end

  # The revision the unit's last gate verified, or nil.
  def verified_unit_head(row)
    meta = row.fetch('metadata')
    head = meta[meta['bf.tester'].to_s == 'true' ? 'bf.tested_head' : 'bf.hand_head'].to_s
    head unless head.empty?
  end

  def needed_units(row)
    JSON.parse(row.fetch('metadata').fetch('bf.unit_needs', '[]'))
  end

  # Whether every unit ROW needs has a verified head. ROW then only waits for
  # its branch, held by its ready marker.
  def needs_verified?(row, units)
    needed_units(row).all? { |need| verified_unit_head(units.fetch(need)) }
  end

  # stop: raise what keeps a dependent from starting instead of recording it.
  def release_dependents(member, stop: false)
    units = unit_round(member)
    meta = units.values.find { |r| r['id'] == member }.fetch('metadata')
    # Once the unit's marker is closed its dependents work: their base stays.
    return if meta['bf.success_gate'] && record(meta['bf.success_gate'])['status'] == 'closed'
    unit = meta.fetch('bf.unit_id')
    units.each_value do |row|
      next unless needed_units(row).include?(unit) && row.fetch('metadata')['bf.ready_gate'] && needs_verified?(row, units)
      begin
        # A person may be resolving the merge of a unit already stopped.
        prepare_unit(row, units, restart: !stop && row.fetch('metadata')['bf.phase'] != 'failed')
      rescue StoreUnavailable
        raise
      rescue StandardError => e
        raise if stop
        warn "unit #{row.fetch('metadata').fetch('bf.unit_id')} cannot start: #{e.message}"
        UnitFailure.record(@bd, @run, row.fetch('id'), e.message)
      end
    end
  end

  def prepare_unit(row, units, restart: false)
    meta = row.fetch('metadata')
    unit = meta.fetch('bf.unit_id')
    needs = needed_units(row)
    marker = record(meta.fetch('bf.ready_gate'))
    raise "ready marker #{marker['id']} belongs to another unit" unless marker.fetch('metadata')['bf.ready_for'] == row['id']
    # Prepared before by a gate that was cut off, whose unit then changed.
    command(*@bd, 'update', marker.fetch('id'), '--status', 'open') if marker['status'] == 'closed'
    out = command('/bin/bash', '-c', '. "$1/worktree.sh"; shift; bf_worktree_unit_needs "$@"', 'prepare-unit', __dir__,
                  @rig, @base, @run, unit, restart ? '1' : '0', *needs.map { |need| verified_unit_head(units.fetch(need)) })
    state, *paths = out.lines.map(&:chomp)
    if state == 'conflict'
      where = paths.empty? ? 'an unfinished merge' : "conflicting changes in #{paths.join(', ')}"
      raise Conflict, "The units #{unit} needs (#{needs.join(', ')}) left #{where}. Resolve and commit the merge in " \
        "#{meta.fetch('bf.worktree')}, then resume the run"
    end
    tip = state.to_s[/\Aready ([a-f0-9]{40}(?:[a-f0-9]{24})?)\z/, 1] || raise("could not prepare unit #{unit}")
    command(*@bd, 'update', row.fetch('id'), '--set-metadata', "bf.base_commit=#{tip}",
            '--unset-metadata', 'bf.phase', '--unset-metadata', 'bf.blocked_by')
    command(*@bd, 'close', marker.fetch('id'), '--reason', "Unit #{unit} starts from #{tip}")
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    action, city, name, rig, base, run, member = ARGV
    raise 'expected release CITY RIG_NAME RIG WORKTREE_BASE RUN MEMBER' unless action == 'release' && member
    flow = DesignFlow.new(city, name, rig, base, run).extend(UnitNeeds)
    flow.with_run { flow.release_dependents(member) }
  rescue StandardError => e
    warn "unit needs: #{e.message}"
    exit 75
  end
end
