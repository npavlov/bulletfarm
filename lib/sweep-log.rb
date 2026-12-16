# frozen_string_literal: true

# The last check (sweep) of one automation: when it ran, who started it and
# what came of it. review-sweep and qa-sweep write it; order list and show,
# and through them the control center and MCP, read it.
#
# One small file per order, <city>/.gc/bulletfarm/sweeps/NAME.json, replaced by
# every check, so it never grows. It is derived data: losing it loses only
# the words on screen, and the next check writes it again. Run history stays
# in beads. Why not gc's order history: docs/orders.md, "The last check".
#
# The caller holds the order file's lock for the whole check, so one check of an
# order writes at a time. A check also holds NAME.lock until it is over: the
# kernel drops that lock when the process dies, which is how a reader tells a
# check still running from one that was killed.
require 'json'
require 'fileutils'
require 'securerandom'
require 'time'

class SweepLog
  RESULTS = %w[started nothing limited paused failed].freeze
  # gc sets ORDER_DIR for an exec order; a check run by hand has none.
  TRIGGERS = %w[interval run_now].freeze
  MAX_BYTES = 16 * 1024
  MAX_MESSAGE = 400
  INTERRUPTED = 'The check was stopped before it finished, for example at its timeout.'
  WORDS = {'running' => 'running now', 'started' => 'started %s', 'nothing' => 'nothing to start', 'limited' => 'at its limit',
           'paused' => 'paused itself', 'failed' => 'failed', 'interrupted' => 'did not finish'}.freeze

  # What an order watches. A check of another repository, from before an
  # edit, says nothing about the order as it is now.
  def self.watch(order)
    %w[forge host repository].map { |key| order.fetch(key).to_s.downcase }.join('/')
  end

  def self.directory(city)
    File.join(city, '.gc', 'bulletfarm', 'sweeps')
  end

  # One line for a person, from what `read` returned.
  def self.describe(check)
    return 'no check recorded' unless check
    runs = check.fetch('startedRuns')
    word = format(WORDS.fetch(check.fetch('result')), "#{runs} #{runs == 1 ? 'run' : 'runs'}")
    by_hand = check.fetch('trigger') == 'run_now' ? ' (Run now)' : ''
    line = "checked #{check['finishedAt'] || check.fetch('startedAt')}#{by_hand}: #{word}"
    %w[started running].include?(check.fetch('result')) ? line : "#{line}. #{check.fetch('message')}"
  end

  # Forgets the checks of NAME and of every order that has no file any more.
  # Call with the orders directory locked exclusively: no check is running.
  def self.forget(city, name, kept)
    Dir.children(directory(city)).each do |entry|
      order = entry[/\A\.?([a-z0-9-]+)\.(?:json|lock|tmp)\z/, 1]
      File.unlink(File.join(directory(city), entry)) if order && (order == name || !kept.include?(order))
    end
  rescue SystemCallError
    nil # Leftover words on screen never stop an order from being changed.
  end

  def initialize(city, name, watch)
    @city, @name, @watch = city, name, watch
    @dir = self.class.directory(city)
    @path = File.join(@dir, "#{name}.json")
  end

  # Records the check the block performs. The block returns the sweep's
  # result ({status:, message:}); what it raises is recorded as a failure
  # and raised again. STARTED is the sweep's own list of runs, read at the end.
  def record(started)
    @id = SecureRandom.hex(8)
    @started, @begun = started, now
    hold
    write(nil, nil)
    result = yield
    finish(result.fetch(:status), result.fetch(:message))
  rescue StandardError => e
    finish('failed', e.message)
    raise
  ensure
    @lock&.close
  end

  # Replaces this check's result, unless a later check has replaced it. STATUS
  # is a sweep result's status or one of RESULTS.
  def finish(status, message)
    status = 'nothing' if status == 'busy' || (status == 'started' && @started.empty?)
    if status == 'failed' && @started.any?
      message = "Started #{@started.size} #{@started.size == 1 ? 'run' : 'runs'}, then failed: #{message}"
    end
    write(status, clean(message))
  end

  # The last check as the order lists print it, or nil when none is recorded
  # for this watch or the file cannot be used.
  def read
    row = stored
    unfinished = row && !row['finishedAt']
    if unfinished && !(running = running?)
      # The check may have finished, or another started, since the first read.
      before, row = row, stored
      running = row && row['id'] != before['id']
    end
    return unless row && row['watch'] == @watch && TRIGGERS.include?(row['trigger'])
    check = {'startedAt' => Time.iso8601(row['startedAt']).utc.iso8601(3), 'trigger' => row['trigger'],
             'startedRuns' => Integer(row['startedRuns'])}
    if row['finishedAt']
      return unless RESULTS.include?(row['result']) && row['message'].is_a?(String)
      check.merge('finishedAt' => Time.iso8601(row['finishedAt']).utc.iso8601(3), 'result' => row['result'],
                  'message' => clean(row['message']))
    elsif running
      check.merge('result' => 'running', 'message' => 'The check is running.')
    else
      check.merge('result' => 'interrupted', 'message' => INTERRUPTED)
    end
  rescue ArgumentError, TypeError
    nil
  end

  private

  def now
    Time.now.utc.iso8601(3)
  end

  def stored
    stat = File.lstat(@path)
    return unless stat.file? && stat.size <= MAX_BYTES
    row = JSON.parse(File.read(@path, encoding: 'UTF-8'))
    row if row.is_a?(Hash) && row['version'] == 1
  rescue JSON::ParserError, SystemCallError
    nil
  end

  # A record that cannot be written never stops the check itself.
  def hold
    FileUtils.mkdir_p(@dir, mode: 0700)
    @lock = File.open(File.join(@dir, "#{@name}.lock"), File::RDWR | File::CREAT | File::NOFOLLOW, 0600)
    @lock.flock(File::LOCK_EX)
  rescue SystemCallError => e
    warn "sweep record: #{e.message}"
  end

  def running?
    File.open(File.join(@dir, "#{@name}.lock"), File::RDONLY | File::NOFOLLOW) do |lock|
      !lock.flock(File::LOCK_SH | File::LOCK_NB)
    end
  rescue SystemCallError
    false
  end

  # Written beside the file and renamed over it, so a reader sees the old or the
  # new record, never half of one. One fixed temporary name per order: a
  # killed writer leaves at most one, and the next check reuses it.
  def write(result, message)
    File.open(@dir) do |dir|
      dir.flock(File::LOCK_EX)
      return if result && stored.to_h['id'] != @id
      temporary = File.join(@dir, ".#{@name}.tmp")
      row = {version: 1, id: @id, watch: @watch, trigger: ENV['ORDER_DIR'].to_s.empty? ? 'run_now' : 'interval',
             startedAt: @begun, startedRuns: @started.size}
      row.merge!(finishedAt: now, result: result, message: message) if result
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC | File::NOFOLLOW, 0600) { |file| file.write(JSON.generate(row)) }
      File.rename(temporary, @path)
    end
  rescue SystemCallError => e
    warn "sweep record: #{e.message}"
  end

  # One short line without terminal codes or credentials: the reason of a
  # failure can quote what gh, glab or git printed.
  def clean(message)
    text = message.to_s.dup.force_encoding('UTF-8').scrub('?').gsub(/\e\[[0-9;?]*[ -\/]*[@-~]/, '')
    secrets.each { |secret| text = text.gsub(secret, '[hidden]') }
    text = text.gsub(/[[:cntrl:] ]+/, ' ').strip
    # The reason says enough without the script that reported it.
    text = text.sub(/\Abash [\w.-]+ exited \d+: (?:bulletfarm: )?(?=\S)/, '')
    text = text.gsub(%r{(://)[^/\s@]+@}, '\1[hidden]@')
               .gsub(/\b(?:gh[a-z]_|github_pat_|gl[a-z]{2,8}-)[A-Za-z0-9_.-]{8,}/, '[hidden]')
               .gsub(/\b((?:proxy-)?authorization["']?\s*[:=]\s*["']?(?:(?:bearer|basic|token)\s+)?)[^\s"',;]+/i, '\1[hidden]')
               .gsub(/\b(bearer\s+)[^\s"',;]{8,}/i, '\1[hidden]')
               .gsub(/([\w-]*(?:token|secret|password|passwd|api[_-]?key)["']?\s*[:=]\s*["']?)[^\s"',;&]+/i, '\1[hidden]')
    text.length > MAX_MESSAGE ? "#{text[0, MAX_MESSAGE - 3]}..." : text
  end

  # The credentials this check could have used: those in its environment and
  # in the city's forge env file (lib/forge-env.sh).
  def secrets
    @secrets ||= begin
      file = File.join(@city, '.gc', 'bulletfarm', 'forge.env')
      saved = File.file?(file) ? File.readlines(file, encoding: 'UTF-8').map { |line| line.scrub.strip.split('=', 2)[1].to_s.delete(%q("')) } : []
      kept = ENV.select { |key, _| key.match?(/TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_?KEY/i) }.values.map { |value| value.dup.force_encoding('UTF-8').scrub }
      (saved + kept).select { |value| value.length >= 8 }.uniq.sort_by { |value| -value.length }
    rescue SystemCallError
      []
    end
  end
end
