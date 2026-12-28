# Run the draft's commands in a disposable worktree and publish one report.
#
#   ruby profile-verify.rb PROFILE RIG REPORT CITY
#
# The commands, and the checks of what they leave behind, run in the environment
# of a gate of CITY (lib/gate-env.sh), so a profile that passes here cannot fail
# a gate for its environment. A command that fails there runs once more in the
# caller's own environment, to say when only the gate's is the reason.
require 'digest'
require 'fileutils'
require_relative 'profile-commands'
require_relative 'final-checks'
require 'open3'
require_relative 'env-isolation'
require 'tempfile'
require 'tmpdir'

def monotonic
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def reap(pid, flags = 0)
  Process.waitpid(pid, flags)
rescue Errno::ECHILD
  # The normal completion path already reaped the command.
end

def terminate_group(pid)
  reap(pid, Process::WNOHANG)
  Process.kill('TERM', -pid)
  sleep 0.1
  reap(pid, Process::WNOHANG)
  Process.kill('KILL', -pid)
rescue Errno::ESRCH
  # The group already exited.
ensure
  reap(pid)
end

# The environment a gate of CITY gives the project's commands.
def gate_environment(city)
  out, status = Open3.capture2('/bin/bash', '-c', '. "$1"; shift; bf_gate_sandbox "$@"', 'gate-env',
                               File.join(__dir__, 'gate-env.sh'), city,
                               'ruby', '--disable-gems', '-e', 'STDOUT.binmode; print Marshal.dump(ENV.to_h)', binmode: true)
  abort 'profile verification: gates cannot run ruby; install it, or run this from a shell that finds it' unless status.success?
  Marshal.load(out)
end

# Whether COMMAND passes with the caller's environment.
def passes_outside?(checkout, command, timeout, environment)
  pid = Process.spawn(environment, '/bin/bash', '-c', command, chdir: checkout, pgroup: true, unsetenv_others: true,
                      in: File::NULL, out: STDERR, err: STDERR)
  began = monotonic
  status = nil
  until status || monotonic - began >= timeout
    _, status = Process.waitpid2(pid, Process::WNOHANG)
    sleep 0.025 unless status
  end
  !status.nil? && status.success?
ensure
  terminate_group(pid) if pid
end

# A verifier that was killed leaves its worktree registered in the rig. Each
# one holds a lock on its directory while it lives; the system drops the lock
# with the process. A directory without one is of an earlier version.
def remove_leftovers(rig)
  list, status = Open3.capture2('git', '-C', rig, 'worktree', 'list', '--porcelain')
  return unless status.success?
  list.scan(%r{^worktree ((?:/private)?/tmp/bf-profile-[^/\n]+)/worktree$}).flatten.each do |scratch|
    lock = File.join(scratch, 'lock')
    if File.file?(lock)
      next unless File.open(lock) { |file| file.flock(File::LOCK_EX | File::LOCK_NB) }
    elsif File.directory?(scratch) && File.mtime(scratch) > Time.now - 86_400
      next
    end
    warn "profile verification: removing #{scratch}, left behind by an interrupted verification"
    system('git', '-C', rig, 'worktree', 'remove', '--force', File.join(scratch, 'worktree')) &&
      FileUtils.rm_rf(scratch)
  end
end

# Whether the start command ended with an error. One that ended well left its
# server in the background.
def start_failed?(pid)
  return false unless pid
  _, status = Process.waitpid2(pid, Process::WNOHANG)
  !status.nil? && !status.success?
rescue Errno::ECHILD
  false
end

# The worktree's changes, as the gates see them: every path that
# `git status --porcelain --untracked-files=all` lists, with its content
# digest so that a later command changing an already dirty file is noticed.
def tree_state(checkout)
  out, status = Open3.capture2('git', '-C', checkout, 'status', '--porcelain', '-z', '--untracked-files=all')
  raise ArgumentError, 'cannot read the verification worktree status' unless status.success?
  state = {}
  entries = out.split("\0")
  until entries.empty?
    entry = entries.shift
    code = entry[0, 2]
    path = entry[3..-1]
    # A rename or copy is followed by its source path.
    entries.shift if code.include?('R') || code.include?('C')
    file = File.join(checkout, path)
    content = if File.symlink?(file) then "link:#{File.readlink(file)}"
              elsif File.file?(file) then Digest::SHA256.file(file).hexdigest
              end
    state[path] = [code, content]
  end
  state
end

# Paths whose status or content differs between two tree states.
def changed_paths(before, after)
  (before.keys | after.keys).reject { |path| before[path] == after[path] }.sort
end

def check_commands(checkout, commands, timeout, environment, prerequisites, outside)
  groups = []
  results = []
  server = nil
  state = tree_state(checkout)
  begin
    commands.each do |key, command|
      # A final check this host cannot run is recorded, not failed: the
      # final gate decides what an unavailable prerequisite means.
      if prerequisites.key?(key)
        began = monotonic
        reason = unavailable_reason(checkout, prerequisites[key], [timeout, prerequisite_timeout].min)
        if reason
          warn "profile verification: #{key} unavailable: #{reason}"
          after = tree_state(checkout)
          results << {name: key, command: command, exit_code: nil, outcome: 'unavailable', reason: reason,
                      duration_ms: ((monotonic - began) * 1000).round, dirty: changed_paths(state, after)}
          state = after
          next
        end
      end
      # Progress for a person following the log.
      warn "profile verification: running #{key}: #{command}"
      began = monotonic
      pid = Process.spawn(environment, '/bin/bash', '-c', command, chdir: checkout, pgroup: true,
                          in: File::NULL, out: STDERR, err: STDERR)
      groups << pid
      server = pid if key == 'start'
      status = nil
      outcome = nil
      loop do
        _, status = Process.waitpid2(pid, Process::WNOHANG)
        elapsed = monotonic - began
        # The local build asks again until the server is ready, so this does too.
        if status && key == 'environment.health' && !status.success? && elapsed < timeout && !start_failed?(server)
          sleep 0.25
          terminate_group(pid)
          groups.delete(pid)
          pid = Process.spawn(environment, '/bin/bash', '-c', command, chdir: checkout, pgroup: true,
                              in: File::NULL, out: STDERR, err: STDERR)
          groups << pid
          next
        end
        break if status
        if key == 'start' && elapsed >= [1, timeout].min
          # A foreground server stays up for the following stop command.
          outcome = 'running'
          break
        elsif elapsed >= timeout
          outcome = 'timeout'
          break
        end
        sleep 0.025
      end
      code = status && (status.exitstatus || 128 + status.termsig)
      duration = ((monotonic - began) * 1000).round
      unless key == 'start' && (outcome == 'running' || code == 0)
        terminate_group(pid)
        groups.delete(pid)
      end
      # Gates require a clean tree after their commands; attribute new
      # changes to the command that made them.
      after = tree_state(checkout)
      result = {name: key, command: command, exit_code: code,
                outcome: outcome || (code.zero? ? 'passed' : 'failed'),
                duration_ms: duration, dirty: changed_paths(state, after)}
      if result[:outcome] == 'failed'
        missing = ProjectCommand.absent(ProjectCommand.named(command), checkout)
        result[:missing] = missing unless missing.empty?
        unless %w[start environment.health stop].include?(key)
          warn "profile verification: #{key} failed; running it once more outside the gate's environment"
          result[:only_in_gate] = true if passes_outside?(checkout, command, timeout, outside.merge(environment))
          after = tree_state(checkout)
        end
      end
      results << result
      state = after
    end
  ensure
    # Includes background jobs created by launch scripts that already exited.
    groups.each { |pid| terminate_group(pid) }
  end
  results
end

# One sentence naming every command that failed or left changes, or nil.
def verification_failure(results, dirty, city)
  reasons = results.map do |r|
    problems = []
    problems << 'timed out' if r[:outcome] == 'timeout'
    if r[:outcome] == 'failed'
      problems << "failed (exit #{r[:exit_code]})"
      problems.last << ": gates do not find #{r[:missing].join(', ')} on their PATH" if r[:missing]
      problems.last << ". It passes in the environment this verification was started from, but not in a gate's, where HOME " \
        "is #{city} and PATH is the one in #{city}/.gc/bulletfarm/gate-path" if r[:only_in_gate]
    end
    problems << "left changes in the worktree: #{r[:dirty].join(', ')}" unless r[:dirty].empty?
    "#{r[:name]} #{problems.join(' and ')}" unless problems.empty?
  end.compact
  unattributed = dirty - results.flat_map { |r| r[:dirty] }
  reasons << "the worktree has changes after the commands ran: #{unattributed.join(', ')}" unless unattributed.empty?
  return nil if reasons.empty?
  reasons.join('; ')
end

begin
  profile_path, rig, report_path, city = ARGV.map { |s| File.expand_path(s) }
  abort 'verification report must differ from profile' if report_path == profile_path
  timeout = Integer(ENV.fetch('BULLETFARM_VERIFY_TIMEOUT', '300'), 10)
  abort 'BULLETFARM_VERIFY_TIMEOUT must be a positive number of seconds' unless timeout.positive?
  bytes = File.binread(profile_path)
  report = nil
  outside = ENV.to_h
  inside = gate_environment(city)
  remove_leftovers(rig)
  Dir.mktmpdir('bf-profile-', '/tmp') do |scratch|
    lock = File.open(File.join(scratch, 'lock'), File::RDWR | File::CREAT, 0600)
    lock.flock(File::LOCK_EX)
    snapshot = File.join(scratch, 'profile.toml')
    File.binwrite(snapshot, bytes)
    json, parsed = Open3.capture2('/bin/bash', File.join(__dir__, 'profile.sh'), 'json', snapshot)
    exit parsed.exitstatus unless parsed.success?
    profile = JSON.parse(json)
    ordered = profile_commands(profile)
    prerequisites = final_checks(profile).to_h { |c| [c[:name], c[:requires]] }
    revision, found = Open3.capture2('git', '-C', rig, 'rev-parse', '--verify', 'HEAD^{commit}')
    abort 'profile verification needs a committed rig revision' unless found.success?
    checkout = File.join(scratch, 'worktree')
    abort 'cannot create profile verification worktree' unless
      system('git', '-C', rig, 'worktree', 'add', '--quiet', '--detach', checkout, revision.strip)
    begin
      # The checks see what a run's checkout has.
      abort 'cannot prepare the profile verification worktree' unless
        system('/bin/bash', '-c', '. "$1/beads.sh"; bf_checkout_hide_beads "$2"', 'hide-beads', __dir__, checkout)
      ENV.replace(inside)
      results = if profile.key?('environment')
                  PreviewIsolation.with_instance(scratch, File.join(scratch, 'ports'), 'verify', profile['environment']['url']) do |environment|
                    check_commands(checkout, ordered, timeout, environment, prerequisites, outside)
                  end
                else
                  check_commands(checkout, ordered, timeout, {}, prerequisites, outside)
                end
      # Background processes are gone now; anything they left still counts.
      dirty = tree_state(checkout).keys.sort
      failure = verification_failure(results, dirty, city)
      report = {profile_sha256: Digest::SHA256.hexdigest(bytes), revision: revision.strip,
                passed: failure.nil?, failure: failure, dirty: dirty, commands: results}
    ensure
      ENV.replace(outside)
      abort 'cannot remove profile verification worktree' unless
        system('git', '-C', rig, 'worktree', 'remove', '--force', checkout)
    end
  end
  Tempfile.create('profile-report', File.dirname(report_path)) do |tmp|
    tmp.write(JSON.pretty_generate(report) + "\n")
    tmp.close
    File.rename(tmp.path, report_path)
  end
  warn "profile verification: #{report[:passed] ? 'passed' : report[:failure]}"
  exit(report[:passed] ? 0 : 1)
rescue SystemCallError, ArgumentError, JSON::ParserError => e
  warn "profile verification: #{e.message}"
  exit 2
end
