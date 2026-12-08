require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'shellwords'
require 'tempfile'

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

begin
  pack, city, name, rig, json, action, *args = ARGV
  usage('expected show, edit, verify, approve or discover') unless %w[show edit verify approve discover].include?(action)
  usage('--json is available for show and verify') if json == '1' && !%w[show verify].include?(action)
  usage('unexpected arguments') unless args.empty? || (action == 'edit' && args.length == 2 && args.first == '--file')
  usage('invalid rig name') unless name.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)
  area = File.join(city, '.gc', 'bulletfarm', 'profiles', name)
  FileUtils.mkdir_p(area)
  File.open(File.join(area, 'lock'), File::RDWR | File::CREAT, 0600) do |lock|
    lock.flock(File::LOCK_EX)
    draft = File.join(area, 'draft.toml')
    report_path = File.join(area, 'verified.json')
    marker = File.join(area, 'confirmed.sha256')
    installed = File.join(rig, '.bulletfarm', 'profile.toml')
    raise 'profile path is a symbolic link' if File.symlink?(File.dirname(installed)) || File.symlink?(installed)
    confirmed = File.file?(marker) && File.file?(installed) &&
                Digest::SHA256.file(installed).hexdigest == File.read(marker).strip
    scout_job = File.join(area, 'scout.json')
    scout = nil
    if File.file?(scout_job)
      job = JSON.parse(File.read(scout_job))
      candidate = File.join(area, job.fetch('run_id'), 'profile.toml')
      receipt = File.join(File.dirname(candidate), 'receipt.json')
      scout = candidate if !job['hidden'] && File.file?(candidate) && File.file?(receipt) && File.file?(candidate + '.verify.json')
    end
    # Human edits win over an in-flight scout. An explicitly requested new
    # discovery is available after its report appears.
    source = [draft, scout, installed].compact.find { |path| File.file?(path) }
    template = "schema = 1\nlanguages = []\n\n[surfaces]\nproject = [\"**\"]\n\n[commands]\n"
    bytes = source ? File.binread(source) : template
    hash = Digest::SHA256.hexdigest(bytes)
    report = [report_path, (scout + '.verify.json' if scout)].compact.map do |path|
      parsed = JSON.parse(File.read(path)) if File.file?(path)
      parsed if parsed && parsed['profile_sha256'] == hash
    end.compact.first
    checker = ['/bin/bash', File.join(pack, 'lib', 'profile.sh')]

    case action
    when 'show'
      state = if source == installed && confirmed then 'confirmed'
              elsif source then 'draft'
              elsif File.file?(scout_job) then 'awaiting scout'
              else 'initial draft' end
      if json == '1'
        puts JSON.generate({state: state, profile: bytes, verification: report})
      else
        puts "Profile (#{state})", bytes
        Array(report && report['commands']).each do |r|
          left = Array(r['dirty']).empty? ? '' : ", left changes: #{r['dirty'].join(', ')}"
          puts "#{r['name']}: #{r['outcome']} (#{r['duration_ms']} ms#{left})"
        end
        puts "Verification failed: #{report['failure']}" if report && report['failure']
      end
    when 'discover'
      puts queue_scout(city, name, rig, area)
    when 'edit'
      Tempfile.create(['edit-', '.toml'], area) do |edit|
        edit.write(args.empty? ? bytes : File.binread(args.last))
        edit.close
        if args.empty?
          editor = Shellwords.split(ENV['VISUAL'] || ENV['EDITOR'] || 'vi')
          raise 'editor failed' if editor.empty? || !system(*editor, edit.path)
        end
        exit 1 unless system(*checker, 'validate', edit.path)
        atomic_write(draft, File.binread(edit.path))
      end
      puts 'Saved draft. Run bulletfarm profile verify to check it.'
    when 'verify'
      # Freeze the exact bytes that the operator requested. A concurrent scout
      # publishes its own draft independently.
      atomic_write(draft, bytes)
      system(*checker, 'verify', draft, rig, report_path)
      code = $?.exitstatus
      if File.file?(report_path)
        checked_report = JSON.parse(File.read(report_path))
        puts JSON.pretty_generate(checked_report) if checked_report['profile_sha256'] == hash
      end
      exit code
    when 'approve'
      raise 'review and verify the draft before approval' unless report && report['passed']
      revision = checked('git', '-C', rig, 'rev-parse', '--verify', 'HEAD^{commit}')
      raise 'rig revision changed since verification' unless report['revision'] == revision
      FileUtils.mkdir_p(File.dirname(installed))
      atomic_write(installed, bytes)
      atomic_write(marker, hash + "\n")
      File.unlink(draft) if File.file?(draft)
      # Keep the source and receipt on disk for inspection. Only an explicit
      # later discovery should replace the approved candidate.
      if File.file?(scout_job)
        job = JSON.parse(File.read(scout_job))
        atomic_write(scout_job, JSON.generate(job.merge('hidden' => true)))
      end
      puts 'Profile confirmed. Commit .bulletfarm/profile.toml in the rig.'
    end
  end
rescue SystemCallError, JSON::ParserError, RuntimeError, ArgumentError, KeyError => e
  warn "profile: #{e.message}"
  exit 1
end
