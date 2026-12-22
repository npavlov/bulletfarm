# Validate a proposed profile against the scout's evidence without executing
# any project command. The validated profile is JSON on stdin.
#
#   ruby profile-tools.rb missing PROFILES_DIR RIG PROFILE_JSON
#
# names what the gates' checks of a confirmed profile need and this
# environment does not have, one "needed|noted, command, program" per line,
# separated by tabs. The programs are the ones a command starts by name and
# the ones the scout found behind it, for example those of a build target. For
# a command edited since, the scout's are only noted.
require 'open3'
require_relative 'profile-commands'

# The scout's proposal under PROFILES_DIR: its commands and their programs.
def scouted(area)
  job = File.join(area, JSON.parse(File.read(File.join(area, 'scout.json'))).fetch('run_id'))
  json, status = Open3.capture2('/bin/bash', File.join(__dir__, 'profile.sh'), 'json', File.join(job, 'profile.toml'), err: File::NULL)
  return {} unless status.success?
  commands = profile_commands(JSON.parse(json))
  JSON.parse(File.read(File.join(job, 'receipt.json'))).fetch('evidence').to_h do |name, entry|
    [name, {command: commands[name], programs: entry.fetch('programs').grep(String)}]
  end
rescue SystemCallError, JSON::ParserError, KeyError, TypeError, NoMethodError
  {}
end

if ARGV.first == 'missing'
  _, area, rig, json = ARGV
  evidence = scouted(area)
  profile_commands(JSON.parse(json)).each do |name, command|
    next unless name == 'install' || PROFILE_CHECKS.include?(name) ||
      (name.start_with?('surface_commands.') && PROFILE_CHECKS.include?(name.split('.').last))
    scout = evidence.fetch(name, {programs: []})
    needed = ProjectCommand.named(command)
    noted = scout[:programs] - needed
    needed += noted if scout[:command] == command
    ProjectCommand.absent(needed.uniq, rig).each { |program| puts "needed\t#{name}\t#{program}" }
    ProjectCommand.absent(noted - needed, rig).each { |program| puts "noted\t#{name}\t#{program}" }
  end
  exit 0
end

begin
  draft, worktree, receipt_path = ARGV
  profile = JSON.parse(STDIN.read)
  commands = profile_commands(profile)
  receipt = JSON.parse(File.read(receipt_path))
  abort 'scout receipt must describe the completed draft' unless
    receipt['receipt'] == 'bulletfarm/scout/v1' && receipt['status'] == 'done' &&
    File.expand_path(receipt.fetch('profile_path')) == File.expand_path(draft)
  evidence = receipt.fetch('evidence')
  abort 'scout evidence must cover exactly the draft commands' unless
    evidence.is_a?(Hash) && evidence.keys.sort == commands.keys.sort
  left_out = receipt['left_out']
  abort "scout receipt must list the CI's verification commands the draft leaves out in left_out, or an empty list" unless
    left_out.is_a?(Array)
  Dir.chdir(worktree) do
    root = File.realpath('.')
    tracked = lambda do |source|
      source.is_a?(String) && !source.start_with?('/') && File.file?(source) &&
        File.realpath(source).start_with?(root + '/') &&
        system('git', '--literal-pathspecs', 'ls-files', '--error-unmatch', '--', source, out: File::NULL, err: File::NULL)
    end
    left_out.each do |entry|
      command, source, reason = entry.values_at('command', 'source', 'reason') if entry.is_a?(Hash)
      abort 'left_out: expected command, source and reason' unless [command, reason].all? { |v| v.is_a?(String) && !v.strip.empty? }
      abort "left_out: #{command} is a command of the draft" if commands.value?(command)
      abort "left_out: the source of #{command} must be a tracked file inside the worktree" unless tracked.call(source)
    end
    evidence.each do |name, entry|
      abort "#{name}: expected source, reason and programs" unless entry.is_a?(Hash)
      source, reason, programs = entry.values_at('source', 'reason', 'programs')
      abort "#{name}: explain the command source" unless reason.is_a?(String) && !reason.strip.empty?
      abort "#{name}: source must be a tracked file inside the worktree" unless tracked.call(source)
      abort "#{name}: invalid shell command" unless system('/bin/bash', '-n', '-c', commands[name])
      abort "#{name}: list the required programs" unless programs.is_a?(Array) && !programs.empty?
      # Also check the leading executable when it is a literal word, even if
      # the receipt accidentally omitted it. The scratch run exercises shell
      # expansions, subcommands, pipelines and named build targets.
      command = commands[name]
      first = command[/\A[ \t]*([A-Za-z0-9_+.\/:\-]+)(?=[ \t\r\n;&|]|\z)/, 1]
      # A final check runs only where its prerequisites hold, so its programs
      # may be missing on this host; its prerequisite commands must parse.
      final = final_checks(profile).find { |c| c[:name] == name }
      final&.fetch(:requires)&.each do |check|
        abort "#{name}: invalid prerequisite command #{check}" unless system('/bin/bash', '-n', '-c', check)
      end
      (programs + [first].compact).uniq.each do |program|
        abort "#{name}: invalid program name" unless program.is_a?(String) && !program.strip.empty?
        abort "#{name}: missing executable #{program}" unless final ||
          system('/bin/bash', '-c', 'command -v -- "$1" >/dev/null', 'scout', program)
      end
    end
  end
rescue SystemCallError, JSON::ParserError, KeyError, ArgumentError => e
  warn "profile tools: #{e.message}"
  exit 1
end
