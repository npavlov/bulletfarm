# Wait out a short outage of the forge or the bead store inside a gate.
#
# gc 1.5.1 counts every run of a step's check that does not pass as a used
# attempt, whatever its exit code, so a gate that gives up on an outage of
# seconds spends an agent's attempt. A gate therefore repeats the one operation
# that failed, never its checks or the agent's work:
#
#   - only an operation whose repetition changes nothing more (a read, a write
#     of the same values, the push of one commit to one branch, a draft the
#     forge allows once per branch), and only a failure a repeat can cure;
#   - for a third of the check's timeout at most, and never in its last tenth,
#     so gc does not cut the gate off.
#
# What the gate waits for is in <city>/.gc/bulletfarm/gate-waits/<attempt>.json
# while it runs: the store may be what is down, and the control center shows it
# on the run (control-center/internal/livestate/gate_waits.go).
#
# When each run of the gate started and ended is appended to
# <city>/.gc/bulletfarm/gate-times/<attempt>.log ("start TIME", "end TIME").
# The store records a gate only when it is over, so this file tells gate time
# from the wait for gc before it (control-center/internal/usage/timing.go). A
# start without an end is a gate that gc cut off. That is rare: a gate whose
# time runs out ends by itself before (GateOutput#capture, GateRetry.watch).
#
# Outside a gate that called GateRetry.start nothing is repeated: an operator's
# command and an agent's step fail at once.
#
#   ruby gate-retry.rb store COMMAND...   the same for a shell gate
require 'fileutils'
require 'json'
require 'open3'
require 'tempfile'
require 'time'

module GateRetry
  # gc's timeout of the pack's shortest checks, until the step's own is known.
  DEFAULT_TIMEOUT = 900
  # Answers that stay the same however often they are asked for.
  PERMANENT = {
    'forge' => /\bHTTP 4(?!08|29)\d\d\b|not found:|unexpected response/i,
    'store' => /Issue \S+ not found|no issues found|validation failed|invalid (metadata|issue|status|id)\b|blocked by|unknown (flag|command)/i,
  }.freeze

  # The gate's state, shared with the commands it runs through their
  # environment. A project's own checks run without it, and without the binary
  # an installed gate names: PROJECT is their env.
  PROJECT = %w[BF_GATE_STARTED BF_GATE_TIMEOUT BF_GATE_WAIT BF_GATE_NAME BF_GATE_PID BF_GATE_TIMES
               BULLETFARM_CC_BIN].map { |key| [key, nil] }.to_h.freeze

  module_function

  def start(city, attempt, run:, step:)
    ENV['BF_GATE_STARTED'] = Time.now.to_f.to_s
    ENV['BF_GATE_TIMEOUT'] = DEFAULT_TIMEOUT.to_s
    ENV['BF_GATE_PID'] = Process.pid.to_s
    ENV['BF_GATE_WAIT'] = File.join(city, '.gc', 'bulletfarm', 'gate-waits', "#{attempt}.json")
    ENV['BF_GATE_TIMES'] = times(city, attempt)
    mark('start')
    name(run: run, step: step)
  end

  def times(city, attempt)
    File.join(city, '.gc', 'bulletfarm', 'gate-times', "#{attempt}.log")
  end

  # Only a report reads the file: a gate that cannot write it still checks.
  def mark(word, path = ENV['BF_GATE_TIMES'])
    return if path.to_s.empty?
    FileUtils.mkdir_p(File.dirname(path), mode: 0700)
    File.open(path, 'a', 0600) { |file| file.write("#{word} #{Time.now.utc.iso8601(3)}\n") }
  rescue SystemCallError => e
    warn "gate: cannot record its time: #{e.message}"
  end

  def active?
    !ENV['BF_GATE_STARTED'].to_s.empty?
  end

  # gc ended the gate at its timeout. It kills only the process it started, so
  # a verifier that process started works on, while gc goes on with the step.
  def cut_off?
    active? && !ENV['BF_GATE_PID'].nil? && gone?(ENV['BF_GATE_PID'])
  end

  def gone?(pid)
    Process.kill(0, pid.to_i)
    false
  rescue Errno::ESRCH
    true
  end

  def name(run:, step:, unit: nil)
    ENV['BF_GATE_NAME'] = JSON.generate({run: run, step: step, unit: unit}.compact)
  end

  # The step's timeout as gc records it on its control: "30m", "90s", "1h30m".
  def timeout=(text)
    parts = text.to_s.scan(/(\d+(?:\.\d+)?)(h|m|s)/)
    seconds = parts.sum { |n, unit| n.to_f * {'h' => 3600, 'm' => 60, 's' => 1}.fetch(unit) }
    ENV['BF_GATE_TIMEOUT'] = seconds.to_s if active? && seconds.positive?
  end

  # The last moment the gate may still wait or work before gc cuts it off.
  def deadline
    Time.at(ENV.fetch('BF_GATE_STARTED').to_f + ENV.fetch('BF_GATE_TIMEOUT').to_f * 0.9)
  end

  # Yields until the block succeeds, its failure is one of `final` or
  # permanent, or the time for waiting is over; then the last failure is raised.
  def repeat(service, final: [])
    since = nil
    pause = ENV.fetch('BF_GATE_PAUSE', '5').to_f
    begin
      result = yield
      recovered(service, since) if since
      result
    rescue SystemCallError, *final
      record(nil) if since
      raise
    rescue StandardError => e
      unless active? && !PERMANENT.fetch(service).match?(e.message)
        record(nil) if since
        raise
      end
      since ||= Time.now
      till = [since + ENV.fetch('BF_GATE_TIMEOUT').to_f / 3, deadline].min
      if Time.now + pause > till
        record(nil)
        raise
      end
      record({for: service, reason: line(e.message), since: since.utc.iso8601, until: till.utc.iso8601}, tried: 1)
      sleep pause
      pause = [pause * 2, 60].min
      retry
    end
  end

  # How often this gate run repeated an operation.
  def tries
    state.fetch('tries', 0)
  end

  def finish
    mark('end') if active?
    File.delete(ENV['BF_GATE_WAIT']) if active? && File.exist?(ENV['BF_GATE_WAIT'])
  rescue SystemCallError
    nil
  end

  def recovered(service, since)
    record(nil)
    warn "gate: waited #{(Time.now - since).round} s for the #{service == 'store' ? 'bead store' : service}"
  end

  # One line of the failure, without credentials a URL may carry.
  def line(text)
    lines = text.lines.map(&:strip).reject { |l| l.empty? || l.start_with?('gc bd: answering from') }
    (lines.last || 'no reason was given').gsub(%r{://[^/@\s]*@}, '://')[0, 300]
  end

  def state
    JSON.parse(File.read(ENV['BF_GATE_WAIT']))
  rescue SystemCallError, TypeError, JSON::ParserError
    {}
  end

  def record(waiting, tried: 0)
    path = ENV['BF_GATE_WAIT']
    FileUtils.mkdir_p(File.dirname(path), mode: 0700)
    data = JSON.parse(ENV.fetch('BF_GATE_NAME', '{}')).merge('tries' => tries + tried, 'waiting' => waiting)
    Tempfile.create('.wait', File.dirname(path)) do |tmp|
      tmp.write(JSON.generate(data))
      tmp.close
      File.rename(tmp.path, path)
    end
  rescue SystemCallError => e
    warn "gate: cannot record what it waits for: #{e.message}" # It still waits.
  end

  # Runs a command and returns its output, repeating it on an outage.
  def command(service, *args)
    repeat(service) do
      out, err, status = Open3.capture3(*args)
      raise CommandFailed.new(status.exitstatus || 1, err) unless status.success?
      warn err unless err.empty?
      out
    end
  end

  class CommandFailed < StandardError
    attr_reader :code

    def initialize(code, text)
      @code = code
      super(text.strip.empty? ? "exit #{code}" : text.strip)
    end
  end

  # gc kills a check that outlives its timeout without a word to the gate.
  # Runs `expired` shortly before that instead, and ends the gate.
  def watch(expired)
    lock = Mutex.new
    Thread.new do
      sleep [deadline - Time.now, 0].max
      lock.synchronize do
        expired.call
        STDOUT.flush
        mark('end') # exit! runs no `ensure`.
        exit!(1)
      end
    end
    result = yield
    lock.lock # A gate that finished has no more to say.
    result
  rescue Exception # also a refusal, or an exit
    lock.lock unless lock.owned?
    raise
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    print GateRetry.command(*ARGV)
  rescue GateRetry::CommandFailed => e
    warn e.message
    exit e.code
  end
end
