require 'json'
require_relative 'path-glob'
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
     verifies: check['verifies'], advisory: check['advisory'] == true}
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

if $PROGRAM_NAME == __FILE__
  begin
    mode, tree, *paths = ARGV
    checks = profile_checks(JSON.parse(STDIN.read), paths)
    checks = checks.select { |entry| entry[:name] == 'install' } if mode == 'run-install'
    if %w[run-checks run-install].include?(mode)
      ProducedFiles.record(tree) do
        checks.each do |entry|
          result = ProjectCommand.run(entry[:command], tree, out: STDERR)
          entry[:exit_code] = result.code
          entry[:missing] = result.missing if result.missing
          unless result.code.zero?
            warn "profile: #{entry[:name]} failed (exit #{entry[:exit_code]})"
            puts JSON.generate(checks.select { |c| c.key?(:exit_code) })
            exit 1
          end
        end
      end
    end
    puts JSON.generate(checks)
  rescue ArgumentError, SystemCallError, JSON::ParserError => e
    warn "profile checks: #{e.message}"
    exit 2
  end
end
