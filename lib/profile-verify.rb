# Run the draft's commands in a disposable worktree and publish one report.
require 'digest'
require_relative 'profile-commands'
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

def check_commands(checkout, commands, timeout, environment)
  groups = []
  results = []
  begin
    commands.each do |key, command|
      began = monotonic
      pid = Process.spawn(environment, '/bin/bash', '-c', command, chdir: checkout, pgroup: true,
                          in: File::NULL, out: STDERR, err: STDERR)
      groups << pid
      status = nil
      outcome = nil
      loop do
        _, status = Process.waitpid2(pid, Process::WNOHANG)
        break if status
        elapsed = monotonic - began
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
      results << {name: key, command: command, exit_code: code,
                  outcome: outcome || (code.zero? ? 'passed' : 'failed'),
                  duration_ms: ((monotonic - began) * 1000).round}
      unless key == 'start' && (outcome == 'running' || code == 0)
        terminate_group(pid)
        groups.delete(pid)
      end
    end
  ensure
    # Includes background jobs created by launch scripts that already exited.
    groups.each { |pid| terminate_group(pid) }
  end
  results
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
    revision, found = Open3.capture2('git', '-C', rig, 'rev-parse', '--verify', 'HEAD^{commit}')
    abort 'profile verification needs a committed rig revision' unless found.success?
    checkout = File.join(scratch, 'worktree')
    abort 'cannot create profile verification worktree' unless
      system('git', '-C', rig, 'worktree', 'add', '--quiet', '--detach', checkout, revision.strip)
    begin
      results = if profile.key?('environment')
                  PreviewIsolation.with_instance(scratch, File.join(scratch, 'ports'), 'verify', profile['environment']['url']) do |environment|
                    check_commands(checkout, ordered, timeout, environment)
                  end
                else
                  check_commands(checkout, ordered, timeout, {})
                end
      report = {profile_sha256: Digest::SHA256.hexdigest(bytes), revision: revision.strip,
                passed: results.all? { |r| %w[passed running].include?(r[:outcome]) }, commands: results}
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
  exit(report[:passed] ? 0 : 1)
rescue SystemCallError, ArgumentError, JSON::ParserError => e
  warn "profile verification: #{e.message}"
  exit 2
end
