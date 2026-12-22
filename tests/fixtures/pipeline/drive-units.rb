# Plays the agents of tests/pipeline/unit_resume_test.sh and runs gc's own
# controls. The design: `total` needs `left` (tested) and `right`; `page` needs
# `total`. Stops on the way:
#
#   1. the Tester of `left` is blocked: resume starts the Tester alone;
#   2. the host loses a tool the checks need, so its gate refuses every
#      attempt: resume runs the gate again and no agent works;
#   3. the Hand of `total` is blocked: resume starts the Hand again.
require 'fileutils'
require 'json'
require 'open3'

PACK, CITY, RIG, BASE, RUN, TOOL = ARGV
NATIVE = ['gc', '--city', CITY, '--rig', 'fixture']
BD = NATIVE + ['bd']
CLI = [File.join(PACK, 'bin/bulletfarm'), '--city', CITY, '--rig', 'fixture']
RECEIPTS = File.join(CITY, '.gc/bulletfarm/receipts', RUN)
TREE = File.join(File.realpath(BASE), RUN, 'run')
AGENTS = %w[backend frontend tester integrator].freeze

def cmd(*args)
  out, err, status = Open3.capture3(*args)
  raise "#{args.inspect}: #{err} #{out}" unless status.success?
  out.strip
end

def rows(*args)
  JSON.parse(cmd(*BD, *args, '--json'))
end

def show(id)
  rows('show', id).first
end

def check(what, expected, got)
  raise "#{what}: expected #{expected.inspect}, got #{got.inspect}" unless expected == got
end

def resume(expected)
  before = roots
  result = JSON.parse(cmd(*CLI, 'resume', RUN, '--json'))
  check('resumed', ['unit', expected, 'implementing'], result.values_at('resumed', 'resumed_step', 'phase'))
  check('one workflow for the stopped unit', 1, (roots - before).size)
  again = Open3.capture3(*CLI, 'resume', RUN, '--json')
  raise "a second resume did something: #{again.inspect}" if again[2].success? || !again[1].include?('nothing to resume')
  check('workflows after the second resume', 1, (roots - before).size)
end

def roots
  rows('list', '--all', '--limit', '0', '--include-ephemeral', '--metadata-field', 'gc.kind=workflow').map { |r| r['id'] }
end

# What stands in the unit's checkout when its agent starts, and its base.
def starts_with(member, *files)
  tree = member.fetch('bf.worktree')
  check("files #{member['bf.unit_id']} starts from", (files + ['seed']).sort, Dir.children(File.join(tree, 'src')).sort)
  check('its base', cmd('git', '-C', tree, 'rev-parse', 'HEAD'), member.fetch('bf.base_commit'))
end

def finish(step, role, fields)
  bead, attempt = step.fetch('id'), Integer(step.fetch('metadata').fetch('gc.attempt'))
  data = {'receipt' => "bulletfarm/#{role}/v1", 'role' => role, 'run_id' => RUN, 'bead_id' => bead, 'attempt' => attempt,
          'status' => 'done', 'summary' => "Fixture #{role}."}.merge(fields)
  path = File.join(RECEIPTS, "#{bead}.json")
  File.write(path, JSON.generate(data))
  cmd('/bin/bash', File.join(PACK, 'lib/receipt.sh'), 'finish', CITY, 'fixture', role, path, RUN, bead, attempt.to_s)
end

RAN = [{'name' => 'test', 'command' => 'test -f tool', 'exit_code' => 0}].freeze

def member_of(step)
  show(show(step.fetch('metadata').fetch('gc.root_bead_id')).fetch('metadata').fetch('gc.drain_member_id')).fetch('metadata')
end

def hand(step, member)
  unit, tree = member.fetch('bf.unit_id'), member.fetch('bf.worktree')
  git = ['git', '-C', tree]
  place = {'unit_id' => unit, 'worktree' => tree, 'branch' => member.fetch('bf.branch')}
  if unit == 'total' && !@refused
    starts_with(member, 'left', 'left-test', 'right')
    @refused = true
    return finish(step, 'implementer', place.merge('status' => 'blocked', 'blocked_reason' => 'The rounding rule is missing.'))
  end
  raise "the Hand of #{unit} was not told why it works again" if unit == 'total' && !member['bf.resume_note'].to_s.include?('The rounding rule is missing.')
  starts_with(member, 'left', 'left-test', 'right', 'total') if unit == 'page'
  File.write(File.join(tree, 'src', unit), "#{unit}\n")
  cmd(*git, 'add', '--', "src/#{unit}")
  cmd(*git, 'commit', '-qm', "Deliver #{unit}", '-m', "Bulletfarm-Unit: #{unit}")
  @commits[unit] = [cmd(*git, 'rev-parse', 'HEAD')]
  finish(step, 'implementer', place.merge('commits' => [{'sha' => @commits[unit].last, 'subject' => "Deliver #{unit}"}],
    'files' => [{'path' => "src/#{unit}", 'status' => 'added'}], 'outside_surface' => [], 'commands' => RAN,
    'acceptance' => [{'criterion' => "src/#{unit} holds #{unit}.", 'met' => true, 'evidence' => 'Read it.', 'commands' => ['test'], 'test_ids' => [unit]}]))
end

def tester(step, member)
  tree = member.fetch('bf.worktree')
  git = ['git', '-C', tree]
  place = {'worktree' => tree, 'branch' => member.fetch('bf.branch')}
  @tests += 1
  return finish(step, 'tester', place.merge('status' => 'blocked', 'blocked_reason' => 'No test data.')) if @tests == 1
  if @tests == 2
    raise 'the Tester was not told why it works again' unless member['bf.resume_note'].to_s.include?('No test data.')
    File.write(File.join(tree, 'src/left-test'), "test\n")
    cmd(*git, 'add', '--', 'src/left-test')
    cmd(*git, 'commit', '-qm', 'Test left', '-m', 'Bulletfarm-Unit: left')
    @commits['left'] << cmd(*git, 'rev-parse', 'HEAD')
    FileUtils.rm_f(TOOL)
  end
  finish(step, 'tester', place.merge('head_sha' => cmd(*git, 'rev-parse', 'HEAD'), 'commands' => RAN,
    'acceptance' => [{'criterion' => 'src/left holds left.', 'test_ids' => ['left'], 'result' => 'pass', 'evidence' => 'Read it.', 'commands' => ['test']}]))
end

def integrator(step)
  git = ['git', '-C', TREE]
  merges = %w[left right total page].map do |unit|
    cmd(*git, 'merge', '--no-ff', '-m', "Integrate #{unit}\n\nBulletfarm-Unit: integrate", "bulletfarm/unit-#{RUN}/#{unit}")
    {'sha' => cmd(*git, 'rev-parse', 'HEAD'), 'why' => "Integrate #{unit}", 'paths' => ["src/#{unit}"]}
  end
  draft = File.join(RECEIPTS, 'draft.md')
  File.write(draft, "Four values.\n")
  finish(step, 'integrator', 'worktree' => TREE, 'branch' => "bulletfarm/run-#{RUN}", 'base_branch' => 'main',
    'head_sha' => cmd(*git, 'rev-parse', 'HEAD'), 'units' => @commits.map { |unit, shas| {'unit_id' => unit, 'commits' => shas} },
    'integration_commits' => merges.uniq { |m| m['sha'] }, 'commands' => RAN, 'pr' => {'title' => 'Report four values', 'body_path' => draft})
end

@commits, @tests, @refused, stops = {}, 0, false, 0
cmd('ruby', '--disable-gems', '-r', File.join(PACK, 'lib/design-flow.rb'),
    '-e', 'flow = DesignFlow.new(*ARGV); flow.with_run { flow.start_units }', CITY, 'fixture', RIG, BASE, RUN)
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 480
loop do
  raise "timed out: #{show(RUN)}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  run = show(RUN)
  meta = run.fetch('metadata')
  break if run['status'] == 'closed'
  ready = rows('ready', '--limit', '0')
  controls, agents = ready.map { |r| [r, r.fetch('metadata', {}) || {}] }.partition { |_, m| m['gc.routed_to'].to_s.end_with?('core.control-dispatcher') }
  agents = agents.select { |_, m| m['gc.attempt'] && AGENTS.include?(m['gc.routed_to'].to_s.delete_prefix('fixture/bulletfarm.')) }
  controls = controls.select { |_, m| %w[ralph workflow-finalize drain check scope-check].include?(m['gc.kind']) }
  controls.each { |item, _| cmd(*NATIVE, 'convoy', 'control', item.fetch('id')) }
  agents.each do |item, m|
    role = m['gc.routed_to'].delete_prefix('fixture/bulletfarm.')
    next integrator(item) if role == 'integrator'
    member = member_of(item)
    role == 'tester' ? tester(item, member) : hand(item, member)
  end
  next unless controls.empty? && agents.empty?
  raise "nothing is ready and the run is #{meta['bf.phase']}" unless meta['bf.phase'] == 'blocked'
  offer = JSON.parse(cmd(*CLI, 'show', RUN, '--progress-only', '--json')).fetch('nextAction')
  check('the run offers to resume the unit', 'unit', offer.dig('resume', 'resumeStep'))
  raise "the run still advises abort: #{offer}" if offer['advanceBy'].include?('abort')
  stops += 1
  case stops
  when 1
    check('blocked by', ['left', 'No test data.'], meta.values_at('bf.blocked_unit', 'bf.blocked_reason'))
    check('the dependent waits', 'skipped', show("#{RUN}-unit-page").fetch('metadata')['bf.phase'])
    resume('test for unit left')
  when 2
    check('attempts the missing tool cost', 4, @tests)
    FileUtils.touch(TOOL)
    resume('test for unit left')
  when 3
    check('no agent repeated the test', 4, @tests)
    check('blocked by', ['total', 'The rounding rule is missing.'], meta.values_at('bf.blocked_unit', 'bf.blocked_reason'))
    resume('implement for unit total')
  end
end
check('stops', 3, stops)
check('phase', 'draft', show(RUN).fetch('metadata')['bf.phase'])
check('published revision', cmd('git', '-C', TREE, 'rev-parse', 'HEAD'),
      cmd('git', '-C', RIG, 'ls-remote', 'origin', "refs/heads/bulletfarm/run-#{RUN}").split.first)
