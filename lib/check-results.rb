# What a run's gates have seen pass, so that the next gate of the run does not
# repeat a check on files it already passed on: a Tester or a repeated attempt
# that changed nothing, a publication that is resumed.
#
# A result is reused only when all of this is the same (docs/profile.md, "When
# a gate does not run a check again"):
#
#   - the git tree of a clean checkout, so one changed byte runs the check;
#   - the checkout itself: a unit's may hold git-ignored files its checks passed
#     with, and the integrated code must pass without them;
#   - the confirmed profile, and the text of the command;
#   - the environment gc gives a gate: PATH, HOME and TMPDIR (lib/gate-env.sh);
#   - the run, and MAX_AGE has not passed: neither a tool updated on the host
#     nor a changed service outside the tree shows in the rest.
#
# Only a pass is kept, and only once the checkout is found unchanged after it. A
# failure drops the earlier pass of the same check. A gate that gc cut off
# keeps nothing: an agent may already be working in its checkout again.
#
# One file per run holds them, <city>/.gc/bulletfarm/check-results/RUN.json:
# outside every worktree and named to no agent. Agents run as the operator's
# user, so no file is out of their reach, nor are the gate scripts and the bead
# store beside it: a forged entry gives an agent nothing it could not take
# there. A reused result therefore names the attempt whose gate ran the check,
# and the project's own CI runs on the draft whatever a gate did.
#
# Only a gate has the file. lib/pipeline-final.rb gives it to lib/profile.sh in
# BF_CHECK_RESULTS, which no project command sees; an agent that runs the same
# checks has none, so its results are neither kept nor reused.
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'tempfile'
require 'time'
require_relative 'gate-retry'

class CheckResults
  MAX_AGE = 6 * 3600
  # Of one run. Files of runs that no gate wrote to for MAX_AGE are removed.
  MAX_ENTRIES = 100
  VARIABLE = 'BF_CHECK_RESULTS'.freeze

  # The value of VARIABLE for a gate of RUN, from inside that gate.
  def self.handover(city, run)
    JSON.generate(file: File.join(city, '.gc', 'bulletfarm', 'check-results', "#{run}.json"),
                  attempt: ENV['GC_BEAD_ID'], gate: (ENV['BF_GATE_PID'] if GateRetry.active?))
  end

  # The results a gate handed over, or none. The variable is gone afterwards.
  def self.received(tree, profile)
    new(tree, profile, ENV.delete(VARIABLE))
  end

  def initialize(tree, profile, handover)
    @tree = tree
    given = handover ? JSON.parse(handover) : {}
    @file, @attempt, @gate = given.values_at('file', 'attempt', 'gate')
    return unless @file
    @files = files
    @same = [File.realpath(@tree), Digest::SHA256.hexdigest(JSON.generate(profile)), ENV.values_at('PATH', 'HOME', 'TMPDIR')]
  rescue StandardError => e
    unavailable(e)
  end

  # Why COMMAND need not run, in words for the run's record; nil when it must.
  def reason(command)
    return unless @file && @files
    entry = (@entries ||= read)[key(command)] or return
    "not run again: it passed on the same files at #{Time.iso8601(entry.fetch('at')).utc.strftime('%Y-%m-%d %H:%M UTC')}, " \
      "in the gate of #{entry.fetch('attempt')}"
  rescue StandardError => e
    unavailable(e)
  end

  # Records the commands that just ran on the checkout.
  def record(passed: [], failed: [])
    return unless @file && @files && !(passed.empty? && failed.empty?)
    return if @gate && GateRetry.gone?(@gate)
    passed = [] unless files == @files
    change do |entries|
      failed.each { |command| entries.delete(key(command)) }
      passed.each { |command| entries[key(command)] = {'at' => Time.now.utc.iso8601, 'attempt' => @attempt} }
    end
  rescue StandardError => e
    unavailable(e)
  end

  private

  # Bookkeeping never fails a check: without it the check runs.
  def unavailable(error)
    warn "check results: not used: #{error.message}"
    @file = nil
  end

  # The tree of the checkout, or nil while it holds uncommitted changes.
  def files
    git('rev-parse', 'HEAD^{tree}').strip if git('status', '--porcelain', '--untracked-files=all').empty?
  end

  def git(*args)
    out, err, status = Open3.capture3('git', '-C', @tree, *args)
    raise "git #{args.first}: #{err.strip}" unless status.success?
    out
  end

  def key(command)
    Digest::SHA256.hexdigest(JSON.generate([@files, *@same, command]))
  end

  # The entries still young enough. A file nobody can parse holds none.
  def read
    now = Time.now
    JSON.parse(File.read(@file)).select { |_, entry| (0..MAX_AGE).cover?(now - Time.iso8601(entry['at'])) && entry['attempt'] }
  rescue Errno::ENOENT, JSON::ParserError, ArgumentError, TypeError, NoMethodError
    {}
  end

  # Units of one run are checked at the same time.
  def change
    dir = File.dirname(@file)
    FileUtils.mkdir_p(dir, mode: 0700)
    File.open(File.join(dir, '.lock'), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      entries = read
      yield entries
      entries = entries.sort_by { |_, entry| entry['at'] }.last(MAX_ENTRIES).to_h
      Tempfile.create('.results', dir) do |tmp|
        tmp.write(JSON.generate(entries))
        tmp.close
        File.rename(tmp.path, @file)
      end
      Dir.children(dir).each do |name|
        path = File.join(dir, name)
        File.delete(path) if name.end_with?('.json') && File.mtime(path) < Time.now - MAX_AGE
      end
    end
  end
end
