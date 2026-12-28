require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'shellwords'
require 'tempfile'
require 'time'
require_relative '../../lib/profile-paths'

# The tail of the verification log returned by show --json.
LOG_LIMIT = 64 * 1024

def atomic_write(path, bytes)
  Tempfile.create('profile', File.dirname(path)) do |tmp|
    tmp.binmode
    tmp.write(bytes)
    tmp.close
    File.rename(tmp.path, path)
  end
end

def checked(*args)
  out, status = Open3.capture2(*args)
  raise "failed to run #{args.first} (exit #{status.exitstatus})" unless status.success?
  out.strip
end

def usage(message)
  warn "profile: #{message}"
  exit 2
end

# Text for JSON: profile and log bytes need not be valid UTF-8.
def text(bytes)
  bytes.dup.force_encoding(Encoding::UTF_8).scrub
end

def options(action, args)
  opts = {}
  until args.empty?
    flag = args.shift
    case flag
    when '--file'
      opts[:file] = args.shift
      usage('--file needs a path') if opts[:file].to_s.empty?
    when '--if-sha256'
      opts[:expect] = args.shift.to_s
      usage('--if-sha256 needs a SHA-256 digest') unless opts[:expect].match?(/\A[0-9a-f]{64}\z/)
    when '--background'
      opts[:background] = true
    else
      usage("unexpected argument #{flag}")
    end
  end
  allowed = {'edit' => %i[file expect], 'approve' => %i[expect], 'verify' => %i[background]}.fetch(action, [])
  usage("unexpected arguments for #{action}") unless (opts.keys - allowed).empty?
  opts
end

def queue_scout(city, name, rig, area)
  revision = checked('git', '-C', rig, 'rev-parse', '--verify', 'HEAD^{commit}')
  checkout = File.join(area, 'inspection')
  # A retry reuses the pending bead and worktree. A later discovery inspects
  # the latest commit after the old assignment has completed.
  marker = File.join(area, 'scout.json')
  gc = ENV.fetch('GC_BIN', 'gc')
  bd = [gc, '--city', city, 'bd', '--rig', name]
  if File.file?(marker)
    previous = JSON.parse(File.read(marker))
    bead = previous.fetch('bead_id')
    item = JSON.parse(checked(*bd, 'show', bead, '--json'))
    item = item.first if item.is_a?(Array)
    unless item.fetch('status') == 'closed'
      if previous['routed']
        return "Setup scout #{bead} is queued."
      end
      checked(gc, '--city', city, 'sling', "#{name}/bulletfarm.scout", bead, '--no-formula', '--no-convoy')
      atomic_write(marker, JSON.generate(previous.merge('routed' => true)))
      return "Queued setup scout #{bead}."
    end
  end
  if File.exist?(checkout)
    checked('git', '-C', rig, 'worktree', 'remove', checkout)
  end
  checked('git', '-C', rig, 'worktree', 'add', '--quiet', '--detach', checkout, revision)
  checked('/bin/bash', '-c', '. "$1/lib/beads.sh"; bf_checkout_hide_beads "$2"', 'hide-beads', File.expand_path('../..', __dir__), checkout)
  run = "profile-#{SecureRandom.uuid}"
  job = File.join(area, run)
  Dir.mkdir(job)
  metadata = {'bf.run_id' => run, 'bf.unit_id' => 'discovery', 'bf.worktree' => checkout,
              'bf.profile_draft' => File.join(job, 'profile.toml'),
              'bf.receipt_path' => File.join(job, 'receipt.json')}
  bead = checked(*bd, 'create', 'Discover the rig project profile', '--silent',
                 '--description', 'Inspect bf.worktree and write the draft and receipt at the paths in the metadata.',
                 '--metadata', JSON.generate(metadata))
  raise 'scout assignment returned no bead id' if bead.empty?
  state = {'bead_id' => bead, 'run_id' => run, 'routed' => false}
  atomic_write(marker, JSON.generate(state))
  checked(gc, '--city', city, 'sling', "#{name}/bulletfarm.scout", bead, '--no-formula', '--no-convoy')
  atomic_write(marker, JSON.generate(state.merge('routed' => true)))
  "Queued setup scout #{bead}."
end

# A verification started by this command, in the foreground or background,
# is alive while its checker process is. A reused process ID belongs to a
# program other than the checker.
def alive?(pid)
  return false unless pid.is_a?(Integer) && pid.positive?
  Process.kill(0, pid)
  out, status = Open3.capture2('ps', '-o', 'command=', '-p', pid.to_s)
  status.success? && out.include?('profile')
rescue Errno::ESRCH
  false
rescue Errno::EPERM
  true
end

def tail(path)
  File.open(path, 'rb') do |f|
    size = f.size
    f.seek([size - LOG_LIMIT, 0].max)
    data = f.read.to_s
    # Start at a whole line when the log was cut.
    data = data.sub(/\A[^\n]*\n/n, '') if size > LOG_LIMIT
    text(data)
  end
end

# The parsed profile, or the reason it is invalid with the scratch path left out.
def parse(checker, area, bytes)
  Tempfile.create(['show-', '.toml'], area) do |tmp|
    tmp.binmode
    tmp.write(bytes)
    tmp.close
    out, err, status = Open3.capture3(*checker, 'json', tmp.path)
    return [JSON.parse(out), nil] if status.success?
    reason = err.lines.map(&:strip).reject(&:empty?).last.to_s
    reason = reason.sub(/\Ajq: error \(at [^)]*\): /, '').sub("#{tmp.path}:", 'line ').sub(tmp.path, 'the profile')
    [nil, reason.empty? ? 'the profile is invalid' : reason]
  end
end

# Everything show reports, read again from disk.
class Profile
  attr_reader :bytes, :digest, :report, :source

  def initialize(pack, city, rig, area)
    @pack = pack
    @city = city
    @rig = rig
    @area = area
    load
  end

  def path(name)
    File.join(@area, name)
  end

  def checker
    ['/bin/bash', File.join(@pack, 'lib', 'profile.sh')]
  end

  def installed
    File.join(@rig, '.bulletfarm', 'profile.toml')
  end

  def load
    raise 'profile path is a symbolic link' if File.symlink?(File.dirname(installed)) || File.symlink?(installed)
    marker = path('confirmed.sha256')
    @confirmed_hash = File.read(marker).strip if File.file?(marker)
    @confirmed = @confirmed_hash && File.file?(installed) &&
                 Digest::SHA256.file(installed).hexdigest == @confirmed_hash
    scout_job = path('scout.json')
    @job = File.file?(scout_job) ? JSON.parse(File.read(scout_job)) : nil
    scout = nil
    if @job
      candidate = File.join(@area, @job.fetch('run_id'), 'profile.toml')
      receipt = File.join(File.dirname(candidate), 'receipt.json')
      scout = candidate if !@job['hidden'] && File.file?(candidate) && File.file?(receipt) && File.file?(candidate + '.verify.json')
    end
    @scout = scout
    # Human edits win over an in-flight scout. An explicitly requested new
    # discovery is available after its report appears.
    draft = path('draft.toml')
    found = [draft, scout, installed].compact.find { |file| File.file?(file) }
    @source = if found.nil? then 'template'
              elsif found == draft then 'draft'
              elsif found == scout then 'scout'
              else 'installed' end
    template = "schema = 1\nlanguages = []\n\n[surfaces]\nproject = [\"**\"]\n\n[commands]\n"
    @bytes = found ? File.binread(found) : template
    @digest = Digest::SHA256.hexdigest(@bytes)
    @report = [path('verified.json'), (scout + '.verify.json' if scout)].compact.map do |file|
      parsed = JSON.parse(File.read(file)) if File.file?(file)
      parsed if parsed && parsed['profile_sha256'] == @digest
    end.compact.first
    self
  end

  # The CI's verification commands the scout left out of its proposal, or nil
  # when its receipt does not say (none yet, or written before it did).
  def left_out
    rows = receipt['left_out']
    return nil unless rows.is_a?(Array)
    rows.select { |row| row.is_a?(Hash) }.map { |row| %w[command source reason].map { |key| [key, row[key].to_s] }.to_h }
  end

  # What the scout says about its proposal, such as tests that already fail or
  # skip themselves, or why it is blocked. Nil when it says nothing.
  def summary
    said = receipt.values_at('summary', 'blocked_reason').grep(String).map(&:strip).reject(&:empty?).uniq
    said.join("\n\n") unless said.empty?
  end

  def receipt
    file = File.join(@area, @job.fetch('run_id'), 'receipt.json') if @job
    parsed = JSON.parse(File.read(file)) if file && File.file?(file)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  def state
    if @confirmed && @digest == @confirmed_hash then 'confirmed'
    elsif @source != 'template' then 'draft'
    elsif @job then 'awaiting scout'
    else 'initial draft' end
  end

  def run
    file = path('verify-run.json')
    return nil unless File.file?(file)
    job = JSON.parse(File.read(file))
    log = path('verify.log')
    {running: alive?(job['pid']), profile_sha256: job['profile_sha256'], started_at: job['started_at'],
     log: File.file?(log) ? tail(log) : ''}
  end

  def revision
    out, status = Open3.capture2e('git', '-C', @rig, 'rev-parse', '--verify', '--quiet', 'HEAD^{commit}')
    status.success? ? out.strip : nil
  end

  # The commands that name a place of this machine: a warning, never a refusal.
  def local_paths(parsed = parse(checker, @area, @bytes).first)
    parsed ? ProfilePaths.find(parsed, city: @city, rig: @rig) : []
  end

  def warn_local_paths
    warning = ProfilePaths.warning(local_paths)
    warn "profile: warning: #{warning}" if warning
  end

  def to_h(message = nil)
    parsed, invalid = parse(checker, @area, @bytes)
    discovery = if @job
                  {bead_id: @job['bead_id'], routed: @job['routed'] == true, candidate: !@scout.nil?, summary: summary, left_out: left_out}.compact
                end
    confirmed = ({profile: text(File.binread(installed)), profile_sha256: @confirmed_hash} if @confirmed)
    out = {state: state, source: @source, profile: text(@bytes), profile_sha256: @digest, parsed: parsed,
           invalid: invalid, verification: @report, confirmed: confirmed, rig_revision: revision,
           verification_run: run, discovery: discovery, local_paths: local_paths(parsed)}
    out[:message] = message if message
    out
  end
end

def respond(json, profile, message)
  if json == '1'
    puts JSON.generate(profile.load.to_h(message))
  else
    puts message
  end
end

begin
  pack, city, name, rig, json, action, *args = ARGV
  usage('expected show, edit, verify, approve or discover') unless %w[show edit verify approve discover].include?(action)
  opts = options(action, args)
  usage('invalid rig name') unless name.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)
  area = File.join(city, '.gc', 'bulletfarm', 'profiles', name)
  FileUtils.mkdir_p(area)
  lock = File.open(File.join(area, 'lock'), File::RDWR | File::CREAT, 0600)
  lock.flock(File::LOCK_EX)
  profile = Profile.new(pack, city, rig, area)
  bytes = profile.bytes
  hash = profile.digest
  draft = profile.path('draft.toml')
  report_path = profile.path('verified.json')

  case action
  when 'show'
    report = profile.report
    if json == '1'
      puts JSON.generate(profile.to_h)
    else
      puts "Profile (#{profile.state})", bytes
      Array(report && report['commands']).each do |r|
        left = Array(r['dirty']).empty? ? '' : ", left changes: #{r['dirty'].join(', ')}"
        puts "#{r['name']}: #{r['outcome']} (#{r['duration_ms']} ms#{left})"
      end
      puts "Verification failed: #{report['failure']}" if report && report['failure']
      puts "The scout says: #{profile.summary}" if profile.summary
      left_out = profile.left_out
      puts 'The scout found no CI verification command left out.' if left_out && left_out.empty?
      (left_out || []).each { |r| puts "Left out: #{r['command']} (#{r['source']}): #{r['reason']}" }
      run = profile.run
      puts "Verification of #{run[:profile_sha256][0, 12]} is running." if run && run[:running]
      profile.warn_local_paths
    end
  when 'discover'
    respond(json, profile, queue_scout(city, name, rig, area))
  when 'edit'
    raise 'the profile changed since it was displayed' if opts[:expect] && opts[:expect] != hash
    Tempfile.create(['edit-', '.toml'], area) do |edit|
      edit.binmode
      edit.write(opts[:file] ? File.binread(opts[:file]) : bytes)
      edit.close
      unless opts[:file]
        editor = Shellwords.split(ENV['VISUAL'] || ENV['EDITOR'] || 'vi')
        raise 'editor failed' if editor.empty? || !system(*editor, edit.path)
      end
      _, reason = parse(profile.checker, area, File.binread(edit.path))
      raise "invalid profile: #{reason}" if reason
      atomic_write(draft, File.binread(edit.path))
    end
    respond(json, profile, 'Saved draft. Run bulletfarm profile verify to check it.')
  when 'verify'
    running = profile.run
    raise 'a verification is already running' if running && running[:running]
    # Freeze the exact bytes that the operator requested. A concurrent scout
    # publishes its own draft independently, and a later edit leaves the
    # checked snapshot alone.
    atomic_write(draft, bytes)
    snapshot = profile.path('verifying.toml')
    atomic_write(snapshot, bytes)
    log = profile.path('verify.log')
    File.binwrite(log, '')
    # The operator's own PATH, or the panel's service's, is where gates find tools.
    checked('/bin/bash', '-c', '. "$1"; bf_gate_path_record "$2"', 'gate-path', File.join(pack, 'lib', 'gate-env.sh'), city)
    command = [*profile.checker, 'verify', snapshot, rig, report_path, city]
    started = Time.now.utc.iso8601
    record = ->(pid) { atomic_write(profile.path('verify-run.json'), JSON.generate(pid: pid, profile_sha256: hash, started_at: started)) }
    if opts[:background]
      # Its own process group, output in the log: it outlives this command.
      pid = Process.spawn(*command, in: File::NULL, %i[out err] => [log, 'a'], pgroup: true)
      Process.detach(pid)
      record.call(pid)
      respond(json, profile, 'Verification started. Run bulletfarm profile show to follow it.')
      exit 0
    end
    reader, writer = IO.pipe
    pid = Process.spawn(*command, in: File::NULL, %i[out err] => writer)
    writer.close
    record.call(pid)
    # Show and edit stay available while the commands run.
    lock.flock(File::LOCK_UN)
    File.open(log, 'ab') do |file|
      loop do
        chunk = reader.readpartial(4096)
        $stderr.write(chunk)
        file.write(chunk)
        file.flush
      end
    rescue EOFError
      # The checker closed its output.
    end
    _, status = Process.wait2(pid)
    code = status.exitstatus || 2
    if File.file?(report_path)
      checked_report = JSON.parse(File.read(report_path))
      puts JSON.pretty_generate(checked_report) if checked_report['profile_sha256'] == hash
    end
    profile.warn_local_paths
    exit code
  when 'approve'
    raise 'the profile changed since it was displayed' if opts[:expect] && opts[:expect] != hash
    report = profile.report
    raise 'review and verify the draft before approval' unless report && report['passed']
    revision = checked('git', '-C', rig, 'rev-parse', '--verify', 'HEAD^{commit}')
    raise 'rig revision changed since verification' unless report['revision'] == revision
    installed = profile.installed
    FileUtils.mkdir_p(File.dirname(installed))
    atomic_write(installed, bytes)
    atomic_write(profile.path('confirmed.sha256'), hash + "\n")
    File.unlink(draft) if File.file?(draft)
    # Keep the source and receipt on disk for inspection. Only an explicit
    # later discovery should replace the approved candidate.
    scout_job = profile.path('scout.json')
    if File.file?(scout_job)
      job = JSON.parse(File.read(scout_job))
      atomic_write(scout_job, JSON.generate(job.merge('hidden' => true)))
    end
    respond(json, profile, 'Profile confirmed for new runs; runs in progress keep the profile they started with. ' \
            'Commit .bulletfarm/profile.toml in the rig.')
    profile.warn_local_paths unless json == '1'
  end
rescue SystemCallError, JSON::ParserError, RuntimeError, ArgumentError, KeyError => e
  warn "profile: #{e.message}"
  exit 1
end
