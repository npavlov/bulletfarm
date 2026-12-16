require 'json'
require_relative 'gate-retry'

# The native success bead keeps every dependent workflow off the Hand pool.
# Record the exact cause on the run and skipped unit members for operators.
city, rig, run, member = ARGV
bd = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig, 'bd']
def checked(*args)
  GateRetry.command('store', *args)
rescue GateRetry::CommandFailed => e
  raise "bead operation failed: #{args[5]}: #{e.message}"
end

begin
  rows = JSON.parse(checked(*bd, 'list', '--all', '--limit', '0', '--metadata-field', "bf.run_id=#{run}", '--json'))
  units = rows.select { |r| r.fetch('metadata', {})['bf.unit_paths'] }
  failed = units.find { |u| u['id'] == member }
  raise 'failed unit has no matching assignment' unless failed
  epoch = failed.fetch('metadata')['bf.rework_generation']
  units.select! { |u| u.fetch('metadata')['bf.rework_generation'] == epoch }
  first = failed.fetch('metadata').fetch('bf.unit_id')
  blocked = [first]
  checked(*bd, 'update', member, '--set-metadata', 'bf.phase=failed')
  loop do
    discovered = units.select do |u|
      meta = u.fetch('metadata')
      !blocked.include?(meta.fetch('bf.unit_id')) && (JSON.parse(meta.fetch('bf.unit_needs', '[]')) & blocked).any?
    end
    break if discovered.empty?
    discovered.each do |u|
      checked(*bd, 'update', u.fetch('id'), '--set-metadata', 'bf.phase=skipped', '--set-metadata', "bf.blocked_by=#{first}")
      blocked << u.fetch('metadata').fetch('bf.unit_id')
    end
  end
  checked(*bd, 'update', run, '--set-metadata','bf.phase=blocked', '--set-metadata', "bf.blocked_unit=#{first}")
rescue StandardError => e
  warn "unit failure tracking: #{e.message}"
  exit 75
end
