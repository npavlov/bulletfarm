# Run the draft's commands in a disposable worktree and publish one report.
require 'digest'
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

def check_commands(checkout, commands, timeout, environment, prerequisites = {})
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
      results << {name: key, command: command, exit_code: code,
                  outcome: outcome || (code.zero? ? 'passed' : 'failed'),
                  duration_ms: duration, dirty: changed_paths(state, after)}
      state = after
    end
  ensure
    # Includes background jobs created by launch scripts that already exited.
    groups.each { |pid| terminate_group(pid) }
  end
  results
end

# One sentence naming every command that failed or left changes, or nil.
def verification_failure(results, dirty)
  reasons = results.map do |r|
    problems = []
    problems << 'timed out' if r[:outcome] == 'timeout'
    problems << "failed (exit #{r[:exit_code]})" if r[:outcome] == 'failed'
    problems << "left changes in the worktree: #{r[:dirty].join(', ')}" unless r[:dirty].empty?
    "#{r[:name]} #{problems.join(' and ')}" unless problems.empty?
  end.compact
  unattributed = dirty - results.flat_map { |r| r[:dirty] }
  reasons << "the worktree has changes after the commands ran: #{unattributed.join(', ')}" unless unattributed.empty?
  return nil if reasons.empty?
  reasons.join('; ')
end

begin
  profile_path, rig, report_path = ARGV.map { |s| File.expand_path(s) }
  abort 'verification report must differ from profile' if report_path == profile_path
  timeout = Integer(ENV.fetch('BULLETFARM_VERIFY_TIMEOUT', '300'), 10)
  abort 'BULLETFARM_VERIFY_TIMEOUT must be a positive number of seconds' unless timeout.positive?
  bytes = File.binread(profile_path)
  report = nil
  Dir.mktmpdir('bf-profile-', '/tmp') do |scratch|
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
      results = if profile.key?('environment')
                  PreviewIsolation.with_instance(scratch, File.join(scratch, 'ports'), 'verify', profile['environment']['url']) do |environment|
                    check_commands(checkout, ordered, timeout, environment, prerequisites)
                  end
                else
                  check_commands(checkout, ordered, timeout, {}, prerequisites)
                end
      # Background processes are gone now; anything they left still counts.
      dirty = tree_state(checkout).keys.sort
      failure = verification_failure(results, dirty)
      report = {profile_sha256: Digest::SHA256.hexdigest(bytes), revision: revision.strip,
                passed: failure.nil?, failure: failure, dirty: dirty, commands: results}
    ensure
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
