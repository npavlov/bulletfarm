# The commands of a project profile that name a place of this machine. The file is
# committed, so such a path is published with it and fails for everyone else.
# That is a warning for a person, never a refusal: on this machine it works.
#
#   ruby profile-paths.rb CITY RIG WORKTREE_BASE < PROFILE_JSON
#
# prints the warning, or nothing.
require 'json'
require_relative 'local-paths'
require_relative 'profile-commands'

module ProfilePaths
  FIX = 'The profile is committed: the path is published with it and fails on any other machine. Name the program alone ' \
    'and run bulletfarm profile verify from a shell that finds it, which adds its folder to the PATH of gates, ' \
    'or use a path inside the repository'.freeze

  module_function

  # [{name:, command:, path:}], one entry per command and path. A final check's
  # prerequisites go under its own name.
  def find(profile, city:, rig:, base: nil)
    commands = profile_commands(profile).to_a
    final_checks(profile).each { |check| check[:requires].each { |command| commands << [check[:name], command] } }
    known = LocalPaths.places(city, rig, base)
    commands.flat_map do |name, command|
      LocalPaths.find(command, known).map { |path| {name: name, command: command, path: path} }
    end
  end

  # One sentence and what to do, or nil.
  def warning(found)
    return if found.empty?
    "#{found.map { |entry| "#{entry[:name]} names #{entry[:path]}" }.join(', ')}, a path of this machine. #{FIX}"
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, base = ARGV
    text = ProfilePaths.warning(ProfilePaths.find(JSON.parse(STDIN.read), city: city, rig: rig, base: base))
    puts text if text
  rescue JSON::ParserError, KeyError, SystemCallError => e
    warn "profile paths: #{e.message}"
    exit 2
  end
end
