# Retain both ends of each stream without buffering a project's full check log.
require 'json'
require 'open3'
require 'fileutils'
require 'tempfile'
require_relative 'gate-retry'

class GateStream
  HALF = 4096
  def initialize(io)
    @start = ''.b
    @tail = ''.b
    @total = 0
    while (chunk = io.read(16_384))
      @total += chunk.bytesize
      @start << chunk.byteslice(0, HALF - @start.bytesize)
      @tail << chunk
      @tail = @tail.byteslice(-HALF, HALF) if @tail.bytesize > HALF
    end
  end

  def truncated?
    @total > 2 * HALF
  end

  def text
    rest = @total - @start.bytesize
    data = if truncated?
      @start + "\n[... gate output trimmed ...]\n" + @tail
    else
      @start + @tail.byteslice(@tail.bytesize - rest, rest)
    end
    data.force_encoding('UTF-8').scrub('?').tr("\u0000", '?')
  end
end

class GateOutput
  # beads: the ones the caller has read already, by id. detach: run COMMAND in a
  # session of its own, without this terminal, as gc's supervisor runs a gate.
  def initialize(city, rig, role, run, command, beads: {}, detach: false)
    @bd = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig, 'bd']
    @iteration = ENV.fetch('GC_BEAD_ID')
    raise 'invalid gate iteration' unless /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/.match?(@iteration)
    @id = "#{@iteration}-gate"
    known = ->(id) { beads.key?(id) ? beads[id].fetch('metadata') : record(id) }
    fields = known.call(@iteration)
    root = fields.fetch('gc.root_bead_id')
    unit = nil
    if run == '--unit'
      assignment = known.call(known.call(root).fetch('gc.drain_member_id'))
      run = assignment.fetch('bf.run_id')
      unit = assignment.fetch('bf.unit_id')
    end
    raise 'invalid gate run' unless /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/.match?(run)
    attempt = Integer(fields.fetch('gc.attempt', 1))
    raise 'invalid gate attempt' unless attempt.positive?
    @identity = {'bf.kind'=>'gate_attempt', 'bf.run_id'=>run, 'bf.gate_root'=>root,
      'bf.gate_step'=>fields.fetch('gc.step_id', role), 'bf.gate_iteration'=>@iteration,
      'bf.gate_attempt'=>attempt}
    @identity['bf.gate_unit'] = unit if unit
    if GateRetry.active?
      GateRetry.name(run: run, step: @identity.fetch('bf.gate_step'), unit: unit)
      control = fields['gc.logical_bead_id'].to_s
      GateRetry.timeout = record(control)['gc.check_timeout'] unless control.empty?
    end
    @dir = File.join(city, '.gc', 'bulletfarm', 'receipts', run, 'gate-logs')
    @detach = detach
    @command = detach ? ['ruby', '--disable-gems', '-e', 'Process.setsid; exec(*ARGV)', *command] : command
  end

  # Every command here reads, or writes the same values when repeated.
  def bd(*args)
    GateRetry.repeat('store') do
      out, diagnostic, status = Open3.capture3(*@bd, *args)
      raise "cannot #{args.first} gate evidence (exit #{status.exitstatus}): #{diagnostic.strip[0, 400]}" unless status.success?
      out
    end
  end

  def record(id)
    row = JSON.parse(bd('show', id, '--json'))
    row = row.fetch(0) if row.is_a?(Array)
    raise "gate bead identity differs: #{id}" unless row.fetch('id') == id
    row.fetch('metadata')
  end

  def capture
    Open3.popen3(*@command) do |stdin, stdout, stderr, child|
      stdin.close
      streams = [stdout, stderr].map { |io| Thread.new { GateStream.new(io) } }.map(&:value)
      result = child.value
      @identity.merge('bf.gate_exit'=>result.exitstatus || 128 + result.termsig,
        'bf.gate_stdout'=>streams[0].text, 'bf.gate_stderr'=>streams[1].text,
        'bf.gate_truncated'=>streams.any?(&:truncated?))
    rescue SignalException
      # The terminal's Ctrl-C does not reach another session.
      stop_group(child.pid) if @detach
      raise
    end
  end

  def stop_group(pid)
    Process.kill('TERM', -pid)
  rescue Errno::ESRCH, Errno::EPERM
    nil # It ended already, or has not started its session yet.
  end

  def with_attempt
    FileUtils.mkdir_p(@dir, mode: 0700)
    File.open(File.join(@dir, @id + '.lock'), 'w', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      yield
    end
  end

  def run
    with_attempt do
      return 75 if record(@iteration)['bf.gate_skip']
      run_locked
    end
  end

  def recorded
    JSON.parse(bd('list', '--all', '--id', @id, '--json')).find { |r| r.fetch('id') == @id }
  end

  # The record is created under a fixed id, so it exists when the answer to an
  # earlier try was lost.
  def save(evidence)
    GateRetry.repeat('store') do
      next bd('update', @id, '--metadata', JSON.generate(evidence)) if recorded
      out, diagnostic, status = Open3.capture3(*@bd, 'create',
        "Gate #{@identity.fetch('bf.gate_step')} attempt #{@identity.fetch('bf.gate_attempt')}",
        '--type', 'task', '--id', @id, '--status', 'closed', '--silent', '--metadata', JSON.generate(evidence))
      raise "cannot create gate evidence (exit #{status.exitstatus}): #{diagnostic.strip[0, 400]}" unless status.success?
      out
    end
  end

  def run_locked(forward: true)
    # The store can stay down after the command finished. The result then waits
    # in a file, and the next check of this attempt (`bulletfarm retry-gate`)
    # delivers it instead of running the command again.
    pending = File.join(@dir, @id + '.pending')
    existing = recorded
    if existing && @identity.any? { |k, v| existing.fetch('metadata')[k].to_s != v.to_s }
      raise 'existing gate record belongs to another attempt'
    end
    if File.file?(pending)
      evidence = JSON.parse(File.binread(pending))
      raise 'pending gate evidence belongs to another attempt' unless @identity.all? { |k, v| evidence[k] == v }
    else
      evidence = capture
      old = existing ? existing.fetch('metadata') : {}
      retries = old.fetch('bf.gate_infra_retries', 0).to_i
      evidence['bf.gate_infra_retries'] = retries + (old['bf.gate_exit'].to_s == '75' ? 1 : 0) + GateRetry.tries
      Tempfile.create('evidence', @dir) do |tmp|
        tmp.write(JSON.generate(evidence))
        tmp.close
        File.rename(tmp.path, pending)
      end
    end
    if forward
      STDOUT.write(evidence.fetch('bf.gate_stdout'))
      STDERR.write(evidence.fetch('bf.gate_stderr'))
    end
    save(evidence)
    File.unlink(pending)
    evidence.fetch('bf.gate_exit')
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, role, run, *command = ARGV
    GateRetry.start(city, ENV.fetch('GC_BEAD_ID'), run: run, step: role)
    exit GateOutput.new(city, rig, role, run, command).run
  rescue StandardError => e
    warn "gate output unavailable: #{e.message}"
    exit 75
  ensure
    GateRetry.finish
  end
end
