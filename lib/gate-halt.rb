# Stop a gc step at the attempt a gate rejected, or whose receipt is blocked
# (lib/receipt.sh), for a person: no further attempt, so no agent works again
# on a cause only a person can fix.
#
# gc 1.5.1's ralph step control evaluates a closed attempt by running its
# check, and after any check that did not pass it starts the next attempt
# until gc.max_attempts, whatever the attempt's failure class. It reads that
# bound before the check runs and attaches the next attempt under the epoch
# fence (gc.control_epoch) it read then. So a gate halts the step by:
#
#   - marking the attempt a hard failure, halted (lib/gate-output.rb);
#   - lowering the control's gc.max_attempts to this attempt; and
#   - advancing the control's epoch, so the attach of a next attempt that gc
#     already decided on loses the fence and gc evaluates the control again.
#     That evaluation sees the failed attempt and the lowered bound, and
#     fails the step without running the gate or an agent again.
require 'json'
require 'open3'
require_relative 'gate-retry'

module GateHalt
  def self.stop(bd, attempt, reason)
    run = lambda do |*args|
      # The same values every time: the epoch is read once, below.
      GateRetry.repeat('store') do
        out, err, status = Open3.capture3(*bd, *args)
        raise "cannot halt #{attempt}: #{err.strip[0, 400]}" unless status.success?
        out
      end
    end
    run.call('update', attempt, '--set-metadata', 'gc.outcome=fail', '--set-metadata', 'gc.failure_class=hard',
             '--set-metadata', "gc.failure_reason=#{reason}", '--set-metadata', 'bf.gate_halted=true')
    row = JSON.parse(run.call('show', attempt, '--json'))
    row = row.first if row.is_a?(Array)
    meta = row.fetch('metadata', {}) || {}
    logical, n = meta['gc.logical_bead_id'].to_s, meta['gc.attempt'].to_s
    return if logical.empty? || !n.match?(/\A[1-9][0-9]*\z/)
    control = JSON.parse(run.call('show', logical, '--json'))
    control = control.first if control.is_a?(Array)
    flags = ['--set-metadata', "gc.max_attempts=#{n}"]
    epoch = (control.fetch('metadata', {}) || {})['gc.control_epoch'].to_s
    flags += ['--set-metadata', "gc.control_epoch=#{epoch.to_i + 1}"] if epoch.match?(/\A[1-9][0-9]*\z/)
    run.call('update', logical, *flags)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, attempt, reason = ARGV
    raise 'expected CITY RIG ATTEMPT REASON' unless reason
    GateHalt.stop([ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig, 'bd'], attempt, reason)
  rescue StandardError => e
    warn "gate halt: #{e.message}"
    exit 75
  end
end
