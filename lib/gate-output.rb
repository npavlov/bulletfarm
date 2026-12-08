# Retain both ends of each stream without buffering a project's full check log.
require 'json'
require 'open3'
require 'fileutils'
require 'tempfile'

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
  def initialize(city, rig, role, run, command)
    @bd = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig, 'bd']
    @iteration = ENV.fetch('GC_BEAD_ID')
    raise 'invalid gate iteration' unless /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/.match?(@iteration)
    @id = "#{@iteration}-gate"
    fields = record(@iteration)
    root = fields.fetch('gc.root_bead_id')
    unit = nil
    if run == '--unit'
      assignment = record(record(root).fetch('gc.drain_member_id'))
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
    @dir = File.join(city, '.gc', 'bulletfarm', 'receipts', run, 'gate-logs')
    @command = command
  end

  def bd(*args)
    out, diagnostic, status = Open3.capture3(*@bd, *args)
    raise "cannot #{args.first} gate evidence (exit #{status.exitstatus}): #{diagnostic.strip[0, 400]}" unless status.success?
    out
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
    end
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
      status = run_locked
      # gc chooses between another attempt and a hard failure from the
      # attempt it read before this gate ran. A verifier that halted the
      # step (lib/gate-halt.rb) marked that attempt a hard failure; exit 75
      # makes gc read it again, and gc then fails the step without running
      # this gate again or starting another attempt. The recorded evidence
      # keeps the verifier's own exit code.
      return 75 if status != 0 && status != 75 && halted?
      status
    end
  end

  def halted?
    m = record(@iteration)
    m['bf.gate_halted'].to_s == 'true' && m['gc.outcome'] == 'fail' && m['gc.failure_class'] == 'hard'
  end

  def run_locked(forward: true)
    # An exec check can be retried after its command finished but the store
    # was unavailable. Deliver that pending result before invoking it again.
    pending = File.join(@dir, @id + '.pending')
    existing = JSON.parse(bd('list', '--all', '--id', @id, '--json')).find { |r| r.fetch('id') == @id }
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
      evidence['bf.gate_infra_retries'] = retries + (old['bf.gate_exit'].to_s == '75' ? 1 : 0)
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
    if existing
      bd('update', @id, '--metadata', JSON.generate(evidence))
    else
      bd('create', "Gate #{@identity.fetch('bf.gate_step')} attempt #{@identity.fetch('bf.gate_attempt')}",
         '--type', 'task', '--id', @id, '--status', 'closed', '--silent', '--metadata', JSON.generate(evidence))
    end
    File.unlink(pending)
    evidence.fetch('bf.gate_exit')
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, role, run, *command = ARGV
    exit GateOutput.new(city, rig, role, run, command).run
  rescue StandardError => e
    warn "gate output unavailable: #{e.message}"
    exit 75
  end
end
