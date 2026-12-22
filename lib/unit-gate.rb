require 'open3'
require_relative 'gate-halt'
require_relative 'project-command'
require_relative 'profile-commands'

def capture(*argv)
  output, status = Open3.capture2(*argv)
  raise IOError, "#{argv.first} could not read gate inputs" unless status.success?
  output
end

begin
  city, rig_name, tree, receipt = ARGV
  metadata = JSON.parse(STDIN.read)
  base = metadata.fetch('bf.base_commit')
  raise ArgumentError, 'expected full base commit' unless /\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/.match?(base)
  paths = JSON.parse(metadata.fetch('bf.unit_paths'))
  raise ArgumentError, 'expected a nonempty unit path list' unless paths.is_a?(Array) && !paths.empty? && paths.all? { |p| p.is_a?(String) }
  git = ['git', '-C', tree]
  capture(*git, 'cat-file', '-e', "#{base}^{commit}")
  unless system(*git, 'merge-base', '--is-ancestor', base, 'HEAD')
    abort 'unit branch no longer contains its assigned base'
  end
  changes = capture(*git, 'status', '--porcelain', '-z', '--untracked-files=all')
  abort 'commit the remaining unit changes before closing the step' unless changes.empty?
  tip = capture(*git, 'rev-parse', 'HEAD').strip
  # The base holds the needed units' code too: their commits are not this unit's.
  JSON.parse(File.read(receipt)).fetch('commits', []).each do |commit|
    sha = commit.fetch('sha')
    abort "reported commit #{sha} is not on the unit branch" unless system(*git, 'merge-base', '--is-ancestor', sha, tip, err: File::NULL)
    abort "reported commit #{sha} was there before this unit started; report only the unit's own commits" if
      system(*git, 'merge-base', '--is-ancestor', sha, base)
  end
  # --no-renames lists both sides of a rename. NULs preserve every valid filename.
  changed = capture(*git, 'diff', '--no-renames', '--name-only', '-z', base, tip, '--').split("\0")
  profile = JSON.parse(capture('/bin/bash', File.join(__dir__, 'profile.sh'), 'confirmed', city, rig_name, tree))
  results = CheckResults.new(tree, profile, CheckResults.handover(city, metadata.fetch('bf.run_id')))
  checks = run_profile_checks(profile_checks(profile, (paths + changed).uniq), tree, results) do |entry|
    puts "Checking #{entry[:name]}: #{entry[:command]}"
    STDOUT.flush
  end
  failed = checks.find { |entry| !entry[:exit_code].zero? }
  if failed && failed[:missing]
    reason = ProjectCommand.missing_reason(failed[:name], failed[:command], failed[:missing])
    GateHalt.stop([ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', rig_name, 'bd'], ENV.fetch('GC_BEAD_ID'), reason)
    abort "#{reason}. No agent works on this step again until a person continues the run"
  end
  abort "#{failed[:name]} failed (exit #{failed[:exit_code]})" if failed
  abort 'unit changed during verification' unless tip == capture(*git, 'rev-parse', 'HEAD').strip &&
    capture(*git, 'status', '--porcelain', '-z', '--untracked-files=all').empty?
rescue IOError, SystemCallError, ArgumentError, KeyError, JSON::ParserError, RuntimeError => e
  warn "Unit gate unavailable: #{e.message}"
  exit 75
end
