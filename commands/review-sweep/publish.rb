require 'digest'
require 'json'
require 'open3'
require 'tempfile'
require_relative '../../lib/gate-retry'
require_relative '../../lib/review_anchors'

class WitnessInfrastructureError < StandardError; end

class WitnessPublication
  LEVELS = %w[critical high medium low].freeze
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

  def ordered_findings(approved, changes, patch)
    approved.map do |item|
      unless item.fetch('confidence') == 'high' && LEVELS.take(3).include?(item.fetch('severity'))
        raise 'final finding does not meet the publication confidence and severity thresholds'
      end
      path_key = item.fetch('side') == 'old' ? 'old_path' : 'path'
      changed = changes.find { |file| file.fetch(path_key) == item.fetch('file') }
      raise "finding outside the reviewed change: #{item.fetch('file')}" unless changed
      ReviewAnchors.changed_position(patch, item.fetch('file'), item.fetch('side'), item.fetch('line'))
      identity = [changed.fetch('path'), item.fetch('side'), item.fetch('line'), item.fetch('claim')]
      [identity, item.merge('path' => changed.fetch('path'))]
    end.sort_by { |key, item| [LEVELS.index(item.fetch('severity')), key] }
  end

  def body(item)
    "#{item.fetch('severity').capitalize}: #{item.fetch('claim')}\n\nImpact: #{item.fetch('impact')}\n\nEvidence: #{item.fetch('evidence')}\n\nSuggested fix: #{item.fetch('suggested_fix')}".gsub('<!--', '&lt;!--')
  end

  # What a review after an earlier one looked at; nil for a full review.
  def covered
    inputs = File.join(@workspace, 'inputs')
    path = File.join(inputs, 'scope.json')
    scope = File.file?(path) ? JSON.parse(File.read(path)) : {}
    return unless scope['scope'] == 'changes'
    count = JSON.parse(File.read(File.join(inputs, 'previous', 'findings.json'))).size
    checked = " and checked whether #{count == 1 ? 'its finding was' : "its #{count} findings were"} fixed" if count.positive?
    "It reviewed the changes since the earlier review of #{scope.fetch('previous_head')}#{checked}."
  end

  # A finding over the inline limit takes one line of the author's attention.
  def line(item)
    "- #{item.fetch('severity').capitalize}: #{item.fetch('file')}:#{item.fetch('line')} #{item.fetch('claim').split.join(' ')}".gsub('<!--', '&lt;!--')
  end

  def review_payload(findings)
    limit = Integer(@meta.fetch('bf.max_inline_comments'))
    comments = findings.take(limit).map do |key, item|
      fingerprint = Digest::SHA256.hexdigest(JSON.generate([@head, key]))[0, 24]
      {path: item.fetch('path'), side: item.fetch('side'), line: item.fetch('line'),
       body: body(item), key: "finding-#{fingerprint}"}
    end
    noun = findings.size == 1 ? 'finding' : 'findings'
    summary = ["Code Review verified #{@head}. #{findings.size} actionable #{noun} with high confidence at medium severity or higher."]
    summary << covered if covered
    rest = findings.drop(limit).map { |_key, item| line(item) }
    summary << "#{comments.empty? ? 'Findings' : 'Further findings'}:\n\n#{rest.join("\n")}" unless rest.empty?
    # The forge adapter reads summary and comments. Every surface of Bullet
    # Farm reads findings: all of them, in full, whatever the comment limit.
    {head_sha: @head, summary: {key: "summary-#{@head}", body: summary.join("\n\n")}, comments: comments,
     findings: findings.map { |_key, item| item }}
  end

  def run(approved, lanes)
    changes = JSON.parse(File.read(File.join(@workspace, 'inputs', 'changes.json')))
    patch = File.binread(File.join(@workspace, 'inputs', 'diff.patch'))
    findings = ordered_findings(approved, changes, patch)
    mode = @meta.fetch('bf.mode')
    raise "unknown review mode: #{mode}" unless %w[report post].include?(mode)
    report = File.join(@workspace, 'report.json')
    Tempfile.create('review', @workspace) do |tmp|
      tmp.write(JSON.generate(review_payload(findings)))
      tmp.flush
      File.rename(tmp.path, report)
    end
    update('bf.verdict' => findings.empty? ? 'pass' : 'changes_requested', 'bf.findings_count' => findings.size,
           'bf.review_lanes' => JSON.generate(lanes))
    if mode == 'report'
      update('bf.posted' => false)
    else
      post(report)
    end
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
