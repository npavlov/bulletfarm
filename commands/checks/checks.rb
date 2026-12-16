require_relative '../../lib/design-flow'
require_relative '../../lib/change-checks'

class Checks < DesignFlow
  include ChangeChecks

  def read
    @item = record(@run)
    @meta = @item['metadata'] || {}
    raise "#{@run} is not a feature run on this rig" unless @item['issue_type'] == 'convoy' && @meta['bf.rig'] == @name && @meta['bf.flow']
    change_checks
  end
end

begin
  city, name, rig, base, run = ARGV
  checks = Checks.new(city, name, rig, base, run || 'finished')
  puts JSON.generate(run ? checks.read : checks.finished_checks)
rescue StandardError => e
  warn "checks: #{e.message}"
  exit 1
end
