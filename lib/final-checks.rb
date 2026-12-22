# The profile's final checks ([final_checks.NAME], docs/profile.md): which
# ones this host can run, and running them on a run branch.
#
#   ruby final-checks.rb probe TREE PROFILE_JSON
#   ruby final-checks.rb run TREE PROFILE_JSON
#
# PROFILE_JSON is a validated profile (lib/profile.sh json) in a file, or -
# for stdin. Every command runs with bash from TREE.
#
# probe runs each check's prerequisite commands and prints one JSON array:
# [{name, command, verifies, advisory, available, reason}]. A check is
# available when every prerequisite exits 0 within
# BULLETFARM_PREREQUISITE_TIMEOUT seconds (default 60); reason says which
# one did not. Exit 0, or 2 when it cannot run.
#
# run probes first. A required (not advisory) check whose prerequisites do
# not hold is a setting to fix: nothing runs and it exits 3. Otherwise each
# available check runs, its output on stderr, and an advisory check that is
# unavailable is skipped. It prints one JSON array:
# [{name, command, verifies, advisory, result, exit_code, reason}], result
# being passed, failed or skipped, with the programs a failed one did not find
# in missing, and exits 1 when a required check failed,
# else 0.
#
# A final check looks at more than the tree, so it runs every time. Only one
# the profile marks reuse = true may stand on an earlier gate's pass
# (lib/check-results.rb); reason then says so.
require 'json'
require 'tempfile'
require_relative 'profile-commands'

def monotonic
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def stop_group(pid)
  Process.kill('TERM', -pid)
  sleep 0.1
  Process.kill('KILL', -pid)
rescue Errno::ESRCH
  # The group already exited.
end

# [exit code or nil on timeout, the last line of its output]
def prerequisite(tree, command, timeout)
  Tempfile.create('bf-prerequisite') do |log|
    pid = Process.spawn('/bin/bash', '-c', command, chdir: tree, pgroup: true, in: File::NULL, out: log, err: log)
    began = monotonic
    status = nil
    loop do
      _, status = Process.waitpid2(pid, Process::WNOHANG)
      break if status
      if monotonic - began >= timeout
        stop_group(pid)
        Process.waitpid(pid)
        return [nil, '']
      end
      sleep 0.05
    end
    stop_group(pid) # nothing it started outlives the check
    log.rewind
    line = log.read.to_s.lines.map(&:strip).reject(&:empty?).last.to_s
    [status.exitstatus || 128 + status.termsig, line[0, 200]]
  end
end

# Why this host cannot run a check whose prerequisites are REQUIRES, or nil.
def unavailable_reason(tree, requires, timeout)
  requires.each do |command|
    code, line = prerequisite(tree, command, timeout)
    next if code == 0
    return "prerequisite `#{command}` did not answer within #{timeout} s" if code.nil?
    return "prerequisite `#{command}` failed (exit #{code})#{line.empty? ? '' : ": #{line}"}"
  end
  nil
end

def prerequisite_timeout
  timeout = Integer(ENV.fetch('BULLETFARM_PREREQUISITE_TIMEOUT', '60'), 10)
  raise ArgumentError, 'BULLETFARM_PREREQUISITE_TIMEOUT must be a positive number of seconds' unless timeout.positive?
  timeout
end

def probe(tree, checks, timeout)
  checks.map do |check|
    reason = unavailable_reason(tree, check[:requires], timeout)
    {name: check[:name], command: check[:command], verifies: check[:verifies], advisory: check[:advisory],
     reuse: check[:reuse], available: reason.nil?, reason: reason}
  end
end

# Run every available check on TREE; see the header for the result.
def run_final_checks(tree, probed, results)
  missing = probed.reject { |c| c[:available] || c[:advisory] }
  probed.map do |check|
    entry = {name: check[:name], command: check[:command], verifies: check[:verifies], advisory: check[:advisory],
             result: 'skipped', exit_code: nil, reason: check[:reason]}
    next entry unless check[:available]
    next entry.merge(reason: "not run: #{missing.map { |c| c[:name] }.join(', ')} cannot run on this host") unless missing.empty?
    if check[:reuse] && (known = results.reason(check[:command]))
      warn "final check: #{check[:name]} #{known}"
      next entry.merge(result: 'passed', exit_code: 0, reason: known)
    end
    warn "final check: running #{check[:name]}: #{check[:command]}"
    result = ProjectCommand.run(check[:command], tree, env: GateRetry::PROJECT, out: STDERR)
    code = result.code
    results.record((code.zero? ? :passed : :failed) => [check[:command]]) if check[:reuse]
    warn "final check: #{check[:name]} #{code.zero? ? 'passed' : "failed (exit #{code})"}"
    entry.merge(result: code.zero? ? 'passed' : 'failed', exit_code: code).merge(result.missing ? {missing: result.missing} : {})
  end
end

def final_checks_main(argv)
  mode, tree, source = argv
  raise ArgumentError, 'expected probe|run TREE PROFILE_JSON' unless %w[probe run].include?(mode) && tree && source
  raise ArgumentError, "not a directory: #{tree}" unless File.directory?(tree)
  profile = JSON.parse(source == '-' ? STDIN.read : File.read(source))
  earlier = CheckResults.received(tree, profile)
  probed = probe(tree, final_checks(profile), prerequisite_timeout)
  if mode == 'probe'
    puts JSON.generate(probed)
    return 0
  end
  results = ProducedFiles.record(tree) { run_final_checks(tree, probed, earlier) }
  puts JSON.generate(results)
  return 3 if probed.any? { |c| !c[:available] && !c[:advisory] }
  results.any? { |r| r[:result] == 'failed' && !r[:advisory] } ? 1 : 0
rescue ArgumentError, KeyError, SystemCallError, JSON::ParserError => e
  warn "final checks: #{e.message}"
  2
end

exit final_checks_main(ARGV) if $PROGRAM_NAME == __FILE__
