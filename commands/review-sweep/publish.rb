require 'digest'
require 'json'
require 'open3'
require 'tempfile'
require_relative '../../lib/gate-retry'
require_relative '../../lib/review_anchors'

class WitnessInfrastructureError < StandardError; end

class WitnessPublication
  LEVELS = %w[critical high medium low].freeze
  # A finding of this review: `known` are the earlier findings it continues
  # (followed.json), `thread` the forge thread that has it, if any. `same` tells
  # that the final review said so, not only that both are on the same line.
  Finding = Struct.new(:key, :item, :known, :same, :thread, :state, :inline, :listed)
  LIB = File.expand_path('../../lib', __dir__)

  def initialize(city, rig, id, workspace, meta)
    @city, @rig, @id, @workspace, @meta = city, rig, id, workspace, meta
    @head = meta.fetch('bf.head_sha')
  end

  def command(*args)
    out, status = Open3.capture2(*args)
    raise "#{File.basename(args.first)} failed (#{status.exitstatus})" unless status.success?
    out
  end

  def forge_command(*args)
    ['/bin/bash', File.join(LIB, 'forge.sh'), '--forge', @meta.fetch('bf.forge'),
     '--host', @meta.fetch('bf.host'), '--repo', @meta.fetch('bf.repository'), *args]
  end

  def ordered_findings(approved, changes, patch, continues = [])
    approved.each_with_index.map do |item, index|
      unless item.fetch('confidence') == 'high' && LEVELS.take(3).include?(item.fetch('severity'))
        raise 'final finding does not meet the publication confidence and severity thresholds'
      end
      path_key = item.fetch('side') == 'old' ? 'old_path' : 'path'
      changed = changes.find { |file| file.fetch(path_key) == item.fetch('file') }
      raise "finding outside the reviewed change: #{item.fetch('file')}" unless changed
      ReviewAnchors.changed_position(patch, item.fetch('file'), item.fetch('side'), item.fetch('line'))
      identity = [changed.fetch('path'), item.fetch('side'), item.fetch('line'), item.fetch('claim')]
      [identity, item.merge('path' => changed.fetch('path')), continues[index] || []]
    end.sort_by { |key, item| [LEVELS.index(item.fetch('severity')), key] }
  end

  def body(item)
    "#{item.fetch('severity').capitalize}: #{item.fetch('claim')}\n\nImpact: #{item.fetch('impact')}\n\nEvidence: #{item.fetch('evidence')}\n\nSuggested fix: #{item.fetch('suggested_fix')}".gsub('<!--', '&lt;!--')
  end

  # What a review after an earlier one looked at; nil for a full review.
  def covered
    return unless changes?
    count = earlier.size
    checked = " and checked whether #{count == 1 ? 'its finding was' : "its #{count} findings were"} fixed" if count.positive?
    "It reviewed the changes since the earlier review of #{scope.fetch('previous_head')}#{checked}."
  end

  def scope
    @scope ||= input('scope.json') || {}
  end

  def changes?
    scope['scope'] == 'changes'
  end

  def earlier
    input('previous', 'findings.json') || []
  end

  def input(*path)
    file = File.join(@workspace, 'inputs', *path)
    JSON.parse(File.read(file)) if File.file?(file)
  end

  def post?
    @meta['bf.mode'] == 'post'
  end

  # What each finding continues, by the final review's checked decision on the
  # earlier findings. A full review decides on none of them: there a finding on
  # the very line of an earlier one counts as that one, and keeps its line in
  # the summary because it may be another defect.
  def follow(findings)
    followed = input('followed.json') || []
    threads = post? && followed.any? { |row| row['key'] } ? own_threads : {}
    findings.map do |key, item, refs|
      known = refs.map { |index| followed[index] }.compact
      same = !refs.empty?
      known = followed.select { |row| row['at'] && row['at'] == item.slice('file', 'line', 'side') } unless same || changes?
      # Of several threads one that is open, then one no person resolved.
      thread = known.map { |row| threads[row['key']] }.compact.min_by { |row| [nil, 'push', 'person'].index(row['resolved_by']) }
      state = if same || !known.empty?
                same && thread && thread['resolved_by'] == 'person' ? 'resolved' : 'open'
              elsif changes? then 'new'
              end
      Finding.new(key, item, known, same, thread, state)
    end
  end

  # Bullet Farm's threads on the change by the key each was posted with.
  def own_threads
    number = @meta.fetch('bf.change_number').to_s
    answer = JSON.parse(GateRetry.command('forge', *forge_command('review-threads', number)))
    raise 'change head moved before posting' unless answer.fetch('head_sha') == @head
    answer.fetch('threads').map { |row| [row.fetch('key'), row] }.to_h
  rescue GateRetry::CommandFailed => e
    raise WitnessInfrastructureError, "could not read the review's threads: #{GateRetry.line(e.message)}"
  end

  # How many findings are not news, and where they are.
  def still_open(findings)
    open, resolved = %w[open resolved].map { |state| findings.select { |finding| finding.state == state } }
    there = open.count { |finding| finding.thread && finding.same }
    said = []
    said << "Still open from the earlier review: #{open.size}#{" (#{there} in existing threads)" if there.positive?}." unless open.empty?
    said << "Not raised again because a person resolved the thread: #{resolved.size}." unless resolved.empty?
    said.join(' ') unless said.empty?
  end

  # A finding over the inline limit takes one line of the author's attention.
  def line(item)
    "- #{item.fetch('severity').capitalize}: #{item.fetch('file')}:#{item.fetch('line')} #{item.fetch('claim').split.join(' ')}".gsub('<!--', '&lt;!--')
  end

  # A finding that has a thread takes no inline place. The others share the
  # places by severity; what does not fit gets a line in the summary.
  def place(findings)
    limit = Integer(@meta.fetch('bf.max_inline_comments'))
    inline = findings.reject(&:thread).take(limit)
    findings.each do |finding|
      finding.inline = inline.any? { |other| other.equal?(finding) }
      finding.listed = !finding.inline && !(finding.thread && finding.same)
    end
  end

  def fingerprint(key)
    "finding-#{Digest::SHA256.hexdigest(JSON.generate([@head, key]))[0, 24]}"
  end

  # The key of the thread a finding has once this review is posted. A
  # report-only review passes on what an earlier one posted.
  def thread_key(finding)
    return finding.thread.fetch('key') if finding.thread
    kept = finding.known.map { |row| row['key'] }.compact.first unless post?
    kept || (fingerprint(finding.key) if finding.inline)
  end

  def record(finding)
    finding.item.merge({'key' => thread_key(finding), 'state' => finding.state, 'listed' => finding.listed}.compact)
  end

  def review_payload(findings, fixed = [])
    place(findings)
    comments = findings.select(&:inline).map do |finding|
      item = finding.item
      {path: item.fetch('path'), side: item.fetch('side'), line: item.fetch('line'),
       body: body(item), key: fingerprint(finding.key)}
    end
    count = actionable(findings).size
    summary = ["Code Review verified #{@head}. #{count} actionable #{count == 1 ? 'finding' : 'findings'} with high confidence at medium severity or higher.",
               covered, still_open(findings)].compact
    rest = findings.select(&:listed).map { |finding| line(finding.item) }
    summary << "#{comments.empty? ? 'Findings' : 'Further findings'}:\n\n#{rest.join("\n")}" unless rest.empty?
    # The forge adapter reads summary and comments. Every surface of Bullet
    # Farm reads findings: all of them, in full, whatever the comment limit.
    {head_sha: @head, summary: {key: "summary-#{@head}", body: summary.join("\n\n")}, comments: comments,
     findings: findings.map { |finding| record(finding) }, fixed: fixed.map { |index| earlier.fetch(index) }}
  end

  # A person closed the discussion of the others.
  def actionable(findings)
    findings.reject { |finding| finding.state == 'resolved' }
  end

  def run(approved, lanes, decided = {})
    changes = JSON.parse(File.read(File.join(@workspace, 'inputs', 'changes.json')))
    patch = File.binread(File.join(@workspace, 'inputs', 'diff.patch'))
    mode = @meta.fetch('bf.mode')
    raise "unknown review mode: #{mode}" unless %w[report post].include?(mode)
    findings = follow(ordered_findings(approved, changes, patch, decided['continues'] || []))
    report = File.join(@workspace, 'report.json')
    Tempfile.create('review', @workspace) do |tmp|
      tmp.write(JSON.generate(review_payload(findings, decided['fixed'] || [])))
      tmp.flush
      File.rename(tmp.path, report)
    end
    count = actionable(findings).size
    update('bf.verdict' => count.zero? ? 'pass' : 'changes_requested', 'bf.findings_count' => count,
           'bf.review_lanes' => JSON.generate(lanes))
    if mode == 'report'
      update('bf.posted' => false)
    else
      reopen(findings)
      post(report)
    end
  end

  # GitLab can resolve a thread by itself when a push changes its line. The
  # defect is still there, so its thread is opened again instead of a new one.
  def reopen(findings)
    findings.select { |finding| finding.same && finding.thread && finding.thread['resolved_by'] == 'push' }.each do |finding|
      GateRetry.command('forge', *forge_command('reopen-thread', @meta.fetch('bf.change_number').to_s, finding.thread.fetch('thread')))
    end
  rescue GateRetry::CommandFailed => e
    raise WitnessInfrastructureError, "could not open a review thread again: #{GateRetry.line(e.message)}"
  end

  def post(report)
    number = @meta.fetch('bf.change_number').to_s
    out, status = Open3.capture2(*forge_command('post-review', number, report))
    raise "post-review failed (#{status.exitstatus})" if out.strip.empty?
    result = JSON.parse(out)
    counts = result.fetch('counts')
    # A partial publish returns a structured result and a nonzero status.
    # Preserve confirmed posts even if a later comment or the label fails.
    confirmed = %w[posted fallback skipped].any? { |key| counts.fetch(key).positive? }
    update('bf.posted' => true) if confirmed
    unless status.success? && result['head_sha'] == @head && counts.fetch('failed').zero? &&
           %w[posted skipped].include?(result.dig('summary', 'status'))
      raise 'forge did not confirm the complete review'
    end
    current = JSON.parse(command(*forge_command('get-pr', number)))
    raise 'change head moved before labeling' unless current.fetch('head_sha') == @head
    command(*forge_command('add-label', number, @meta.fetch('bf.reviewed_label')))
  end

  def update(fields)
    GateRetry.command('store', ENV.fetch('GC_BIN', 'gc'), '--city', @city, '--rig', @rig, 'bd', 'update', @id,
                      *fields.flat_map { |key, value| ['--set-metadata', "#{key}=#{value}"] })
  rescue GateRetry::CommandFailed => e
    raise WitnessInfrastructureError, e.message
  end
end
