# Stop a gc step at the attempt a gate rejected, or whose receipt is blocked
# (lib/receipt.sh), for a person: no further attempt, so no agent works again
# on a cause only a person can fix.
#
# gc's ralph step control evaluates a closed attempt by running its check, and
# after any check that did not pass it starts the next attempt until
# gc.max_attempts, whatever the attempt's failure class. It reads that bound
# before the check runs and attaches the next attempt under the epoch fence
# (gc.control_epoch) it read then. So a gate halts the step by:
#
#   - marking the attempt a hard failure, halted (lib/gate-output.rb);
#   - lowering the control's gc.max_attempts to this attempt; and
#   - advancing the control's epoch, so the attach of a next attempt that gc
#     already decided on loses the fence and gc evaluates the control again.
#     That evaluation sees the failed attempt and the lowered bound, and
#     fails the step without running the gate or an agent again.
#
# A check that times out counts as one that did not pass, and gc 1.5.3 kills
# only the check's own process: the verifier under it goes on and may halt the
# step after gc attached the next attempt. A gate therefore halts before any
# slow work that follows from its verdict, and `settle` closes an attempt that
# was attached all the same.
#
#   ruby gate-halt.rb CITY RIG ATTEMPT REASON
#   ruby gate-halt.rb settle CITY RIG ATTEMPT REASON   only the last part
require 'json'
require 'open3'
require_relative 'gate-retry'

module GateHalt
  module_function

  # Returns the step's control, or nil for a step without one. A caller with
  # work left passes settle: false and settles when that work is done.
  def stop(bd, attempt, reason, settle: true)
    fail_attempt(bd, attempt, reason)
    logical, n = control_of(bd, attempt)
    return unless logical
    flags = ['--set-metadata', "gc.max_attempts=#{n}"]
    epoch = show(bd, logical)['metadata'].to_h['gc.control_epoch'].to_s
    flags += ['--set-metadata', "gc.control_epoch=#{epoch.to_i + 1}"] if epoch.match?(/\A[1-9][0-9]*\z/)
    run(bd, attempt, 'update', logical, *flags)
    settle(bd, attempt, reason) if settle
    logical
  end

  # After gc cut the gate off: close every later attempt gc attached, until gc
  # has evaluated the lowered bound and closed the control. gc may still be
  # creating the attempt, having passed the fence before the halt was written.
  # While the gate runs in time gc waits for it, and there is nothing to do.
  def settle(bd, attempt, reason)
    return unless GateRetry.cut_off?
    logical, n = control_of(bd, attempt)
    return unless logical
    give_up = Time.now + ENV.fetch('BF_HALT_SETTLE', '900').to_f
    until show(bd, logical)['status'] == 'closed'
      rows = JSON.parse(run(bd, attempt, 'list', '--all', '--limit', '0', '--metadata-field', "gc.logical_bead_id=#{logical}", '--json'))
      rows.each do |row|
        meta = row['metadata'].to_h
        # gc writes no kind on a step's first attempt and "task" on later ones.
        next unless ['', 'task'].include?(meta['gc.kind'].to_s) && meta['gc.attempt'].to_i > n && row['status'] != 'closed'
        fail_attempt(bd, row.fetch('id'), reason)
        run(bd, attempt, 'close', row.fetch('id'))
      end
      raise "gc did not end the halted step #{logical}" if Time.now > give_up
      sleep ENV.fetch('BF_GATE_PAUSE', '5').to_f
    end
  end

  def fail_attempt(bd, attempt, reason)
    run(bd, attempt, 'update', attempt, '--set-metadata', 'gc.outcome=fail', '--set-metadata', 'gc.failure_class=hard',
        '--set-metadata', "gc.failure_reason=#{reason}", '--set-metadata', 'bf.gate_halted=true')
  end

  def control_of(bd, attempt)
    meta = show(bd, attempt)['metadata'].to_h
    logical, n = meta['gc.logical_bead_id'].to_s, meta['gc.attempt'].to_s
    [logical, n.to_i] unless logical.empty? || !n.match?(/\A[1-9][0-9]*\z/)
  end

  def show(bd, id)
    row = JSON.parse(run(bd, id, 'show', id, '--json'))
    row.is_a?(Array) ? row.first : row
  end

  # The same values every time: a repeated command changes nothing more.
  def run(bd, attempt, *args)
    GateRetry.repeat('store') do
      out, err, status = Open3.capture3(*bd, *args)
      raise "cannot halt #{attempt}: #{err.strip[0, 400]}" unless status.success?
      out
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    verb = ARGV.first == 'settle' ? ARGV.shift : 'stop'
    city, rig, attempt, reason = ARGV
    raise 'expected [settle] CITY RIG ATTEMPT REASON' unless reason
    GateHalt.public_send(verb, [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig, 'bd'], attempt, reason)
  rescue StandardError => e
    warn "gate halt: #{e.message}"
    exit 75
  end
end
