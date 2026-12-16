require 'json'
require 'open3'
require 'optparse'
require_relative '../../lib/design-flow'
require_relative '../../lib/spec'

def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise [err.strip, out.strip].reject(&:empty?).join("\n") unless status.success?
  out.strip
end

begin
  city, name, rig, base, json = ARGV.shift(5)
  mode = 'manual'
  flow_kind = 'full'
  tester = true
  questions = 'ask'
  resume = nil
  opts = OptionParser.new do |p|
    p.on('--mode MODE', %w[manual automatic]) { |v| mode = v }
    p.on('--flow FLOW', %w[full direct]) { |v| flow_kind = v }
    p.on('--no-tester') { tester = false }
    p.on('--questions MODE', %w[ask assume]) { |v| questions = v }
    p.on('--resume RUN') { |v| resume = v }
  end
  opts.parse!(ARGV)
  raise OptionParser::InvalidArgument, 'expected exactly one spec, or --resume RUN' unless ARGV.length == (resume ? 0 : 1)
  raise OptionParser::InvalidArgument, '--no-tester is available only with --flow direct' if !tester && flow_kind != 'direct'
  raise OptionParser::InvalidArgument, 'invalid run id' if resume && !resume.match?(/\A[a-z0-9][a-z0-9-]*\z/)
  pack = File.expand_path('../..', __dir__)
  # Name only the failing checks: the passing ones are noise in a refusal.
  report, preflight_err, = Open3.capture3(File.join(pack, 'bin/bulletfarm'), '--city', city, '--rig', name, 'preflight', '--json')
  ready = begin
    JSON.parse(report)
  rescue JSON::ParserError
    raise "preflight could not run: #{preflight_err.strip}"
  end
  # Whether the target branch carries the confirmed profile is asked below, of
  # the commit a new run starts from. A resumed run keeps its own commit and
  # the profile pinned with it.
  failed, branch = Array(ready['checks']).reject { |c| c['ok'] }.partition { |c| c['name'] != 'profile-branch' }
  unless ready['ready'] == true || (failed.empty? && !branch.empty?)
    failing = failed.map do |c|
      fix = c['fix'].to_s
      "#{c['name']}: #{c['detail']}#{" (fix: #{fix})" unless fix.empty?}"
    end
    raise "preflight failed: #{failing.empty? ? preflight_err.strip : failing.join('; ')}"
  end
  gc = [ENV.fetch('GC_BIN', 'gc'), '--city', city, '--rig', name]
  bd = gc + ['bd']
  if resume
    row = JSON.parse(checked(*bd, 'show', resume, '--json')).first
    meta = row.fetch('metadata')
    raise 'expected a full-flow run on this rig' unless row['issue_type'] == 'convoy' && %w[full direct].include?(meta['bf.flow']) && meta['bf.rig'] == name
    run, target, ref, flow_kind = resume, meta.fetch('bf.target'), meta.fetch('bf.spec_ref'), meta.fetch('bf.flow')
    start = meta['bf.start_commit'].to_s
    unless start.match?(/\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/)
      raise 'legacy run has no pinned starting commit; dispatch a new run instead of guessing its origin'
    end
  else
    rig_data = JSON.parse(checked(*gc, 'rig', 'list', '--json')).fetch('rigs').find { |r| r['name'] == name && !r['hq'] }
    raise 'rig has no default branch' unless rig_data && !(target = rig_data['default_branch']).to_s.empty?
    checked('git', 'check-ref-format', "refs/heads/#{target}")
    checked('git', '-C', rig, 'fetch', '--no-tags', '--no-write-fetch-head', 'origin', "+refs/heads/#{target}:refs/remotes/origin/#{target}")
    revision = checked('git', '-C', rig, 'rev-parse', "refs/remotes/origin/#{target}^{commit}")
    start = revision
    spec = RunSpec.new(rig, ARGV.first, revision)
    # The run's worktree reads the profile committed at its pinned commit.
    # Refuse before recording a run that could never prepare. The run keeps
    # this confirmed profile when a person approves a changed one later.
    profile = checked('/bin/bash', File.join(pack, 'lib/profile.sh'), 'confirmed-at', city, name, rig, revision)
    raise 'profile check returned no digest' unless profile.match?(/\A[0-9a-f]{64}\z/)
    ref = spec.reference
    attrs = {'bf.rig' => name, 'bf.flow' => flow_kind, 'bf.mode' => mode,
             'bf.phase' => 'preparing', 'bf.plan_generation' => (flow_kind == 'full' ? '1' : '0'),
             'bf.spec_ref' => ref, 'bf.target' => target, 'bf.start_commit' => start,
             'bf.profile_sha256' => profile, 'bf.questions' => questions}
    if flow_kind == 'full'
      attrs['bf.crew_policy'] = 'specialists'
    else
      attrs['bf.tester'] = tester.to_s
    end
    {'bf.forge'=>'BF_DISPATCH_FORGE','bf.forge_repo'=>'BF_DISPATCH_REPO','bf.forge_host'=>'BF_DISPATCH_HOST'}.each do |key, env|
      attrs[key] = ENV[env] unless ENV[env].to_s.empty?
    end
    # A native owned convoy in the rig store, with dispatch settings written
    # atomically. Empty gc convoy create uses the city store even with --rig.
    title = ref.match?(/\Ahttps?:\/\//i) ? 'Linked specification' : File.basename(ref)
    run = checked(*bd, 'create', "Feature: #{title}", '--type', 'convoy', '--labels', 'owned',
                  '--metadata', JSON.generate(attrs), '--silent')
  end
  raise 'invalid convoy ID returned by gc' unless run.match?(/\A[a-z0-9][a-z0-9-]*\z/)
  lib = File.join(pack, 'lib')
  tree = checked('/bin/bash', '-c', '. "$1/worktree.sh"; bf_worktree_run "$2" "$3" "$4" "$5" "$6"',
                 'prepare-run', lib, rig, base, run, target, start)
  # Re-read pinned startup state under the same lock used by subsequent
  # approvals. Concurrent resumes can only prepare/attach a generation once.
  lock_dir = File.join(city, '.gc/bulletfarm/run-locks', name)
  FileUtils.mkdir_p(lock_dir)
  File.open(File.join(lock_dir, run), 'a', 0600) do |lock|
    lock.flock(File::LOCK_EX)
    row = JSON.parse(checked(*bd, 'show', run, '--json')).first
    if row.fetch('metadata')['bf.phase'] == 'preparing'
      spec = RunSpec.new(rig, ref, start)
      checked('/bin/bash', File.join(lib, 'profile.sh'), 'confirmed', city, name, tree)
      spec.prepare(tree, run)
      initial = checked('git', '-C', tree, 'rev-parse', 'HEAD')
      checked(*bd, 'update', run, '--set-metadata', "bf.spec_dir=#{spec.directory(run)}",
              '--set-metadata', "bf.implementation_base=#{initial}", '--set-metadata', 'bf.phase=queuing')
    end
  end
  flow = DesignFlow.new(city, name, rig, base, run)
  result = flow.with_run(flows: %w[full direct]) do
    if flow.field('phase') == 'queuing'
      flow_kind == 'direct' ? flow.queue_direct : flow.queue_architect
    else
      flow.state
    end
  end
  puts(json == '1' ? JSON.generate(result) : "Run #{run}: #{result.fetch('phase')}")
rescue OptionParser::ParseError => e
  warn "dispatch: #{e.message}"
  exit 2
rescue StandardError => e
  warn "dispatch: #{e.message}"
  if defined?(run) && run
    warn "dispatch: run #{run} did not start. Resume with bulletfarm resume #{run}, " \
         "or abort it with bulletfarm abort #{run}"
  end
  exit 1
end
