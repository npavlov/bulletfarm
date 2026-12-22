require 'json'
require_relative 'path-glob'
require_relative 'check-results'
require_relative 'project-command'
require_relative 'produced-files'

PROFILE_CHECKS = %w[build lint typecheck test].freeze

# A distinct evidence/report key for every command in the profile.
def profile_commands(profile)
  flat = {}
  commands = profile.fetch('commands')
  %w[install build test lint typecheck format].each { |k| flat[k] = commands[k] if commands.key?(k) }
  profile.fetch('surface_commands', {}).each do |area, overrides|
    overrides.each { |k, value| flat["surface_commands.#{area}.#{k}"] = value }
  end
  final_checks(profile).each { |check| flat[check[:name]] = check[:command] }
  flat['start'] = commands['start'] if commands.key?('start')
  flat['environment.health'] = profile['environment']['health'] if profile.key?('environment')
  flat['stop'] = commands['stop'] if commands.key?('stop')
  flat
end

# The final checks a profile declares ([final_checks.NAME]): integration or
# contract commands the final gate runs on the whole run branch, each with
# the prerequisite commands that tell whether this host can run it.
def final_checks(profile)
  profile.fetch('final_checks', {}).map do |key, check|
    {name: "final_checks.#{key}", command: check.fetch('command'), requires: check.fetch('requires', []),
     verifies: check['verifies'], advisory: check['advisory'] == true, reuse: check['reuse'] == true}
  end
end

# The checks for PATHS, or for the whole rig without any. The profile's install
# command comes first, once for all of them.
def profile_checks(profile, paths)
  global = profile.fetch('commands')
  overrides = profile.fetch('surface_commands', {})
  matches = paths.map do |path|
    raise ArgumentError, "expected a repository-relative changed path: #{path.inspect}" if
      path.empty? || path.start_with?('/') || (path.split('/') & %w[. ..]).any?
    profile.fetch('surfaces').keys.select do |area|
      profile['surfaces'][area].any? { |pattern| bf_path_matches?(pattern, path) }
    end
  end
  # Narrow only if every path is owned unambiguously by the very same area.
  area = matches.first.first if !matches.empty? && matches.uniq.length == 1 && matches.first.length == 1
  checks = []
  checks << {name: 'install', command: global['install']} if global.key?('install')
  PROFILE_CHECKS.each do |key|
    if area && overrides.key?(area)
      command = overrides[area][key]
      checks << {name: "surface_commands.#{area}.#{key}", command: command} if command
    elsif global.key?(key)
      checks << {name: key, command: global[key]}
    else
      # A rig can provide area-specific checks with no aggregate command.
      overrides.each do |surface, custom|
        checks << {name: "surface_commands.#{surface}.#{key}", command: custom[key]} if custom.key?(key)
      end
    end
  end
  checks.uniq { |entry| entry[:command] }
end

# Runs CHECKS in order until one fails, and notes on each that has a result its
# exit_code, the programs it did not find (missing), and as reason that an
# earlier gate's result stands for it (lib/check-results.rb). Yields each check
# before it runs.
#
# The checks after install are reused together or not at all: one may work with
# what another left in the checkout, which no commit holds. For the same reason
# install always runs, for the next agent in this checkout too, and with
# BUILD_AGAIN the build, for the commands that follow these checks.
def run_profile_checks(checks, tree, results, build_again: false, out: STDOUT)
  known = checks.map { |entry| results.reason(entry[:command]) unless entry[:name] == 'install' }
  known.clear unless checks.zip(known).all? { |entry, reason| reason || entry[:name] == 'install' }
  ran = []
  ProducedFiles.record(tree) do
    checks.zip(known).each do |entry, reason|
      if reason && !(build_again && entry[:name].split('.').last == 'build')
        out.puts "Checking #{entry[:name]}: #{reason}"
        entry.merge!(exit_code: 0, reason: reason)
        next
      end
      yield entry if block_given?
      result = ProjectCommand.run(entry[:command], tree, env: GateRetry::PROJECT, out: out)
      entry[:exit_code] = result.code
      entry[:missing] = result.missing if result.missing
      ran << entry unless entry[:name] == 'install'
      break unless result.code.zero?
    end
  end
  passed, failed = ran.partition { |entry| entry[:exit_code].zero? }.map { |list| list.map { |entry| entry[:command] } }
  results.record(passed: failed.empty? ? passed : [], failed: failed)
  checks.select { |entry| entry.key?(:exit_code) }
end

if $PROGRAM_NAME == __FILE__
  begin
    mode, tree, *paths = ARGV
    profile = JSON.parse(STDIN.read)
    checks = profile_checks(profile, paths)
    checks = checks.select { |entry| entry[:name] == 'install' } if mode == 'run-install'
    if %w[run-checks run-install].include?(mode)
      # The final checks may need what the build makes.
      checks = run_profile_checks(checks, tree, CheckResults.received(tree, profile),
                                  build_again: final_checks(profile).any?, out: STDERR)
      failed = checks.find { |entry| !entry[:exit_code].zero? }
      if failed
        warn "profile: #{failed[:name]} failed (exit #{failed[:exit_code]})"
        puts JSON.generate(checks)
        exit 1
      end
    end
    puts JSON.generate(checks)
  rescue ArgumentError, SystemCallError, JSON::ParserError => e
    warn "profile checks: #{e.message}"
    exit 2
  end
end
