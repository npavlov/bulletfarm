require 'digest'
require 'json'
require 'open3'
require 'tempfile'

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

  def summarize(receipts, changes)
    unique = {}
    receipts.each do |receipt|
      receipt.fetch('findings').each do |item|
        path_key = item.fetch('side') == 'old' ? 'old_path' : 'path'
        changed = changes.find { |file| file.fetch(path_key) == item.fetch('file') }
        raise "finding outside the reviewed change: #{item.fetch('file')}" unless changed
        next if item.fetch('severity') == 'low'
        # Preserve independent defects on one line and fold matching claims
        # across lanes, retaining the highest reported severity.
        claim = item.fetch('claim').downcase.gsub(/[[:punct:][:space:]]+/, ' ').strip
        identity = [changed.fetch('path'), item.fetch('side'), item.fetch('line'), claim]
        previous = unique[identity]
        rank = LEVELS.index(item.fetch('severity'))
        if previous.nil? || rank < LEVELS.index(previous.fetch('severity'))
          unique[identity] = item.merge('path' => changed.fetch('path'))
        end
      end
    end
    unique.sort_by { |key, item| [LEVELS.index(item.fetch('severity')), key] }
  end

  def body(item)
    "#{item.fetch('severity').capitalize}: #{item.fetch('claim')}\n\nEvidence: #{item.fetch('evidence')}\n\nSuggested fix: #{item.fetch('suggested_fix')}".gsub('<!--', '&lt;!--')
  end

  def review_payload(findings)
    limit = Integer(@meta.fetch('bf.max_inline_comments'))
    comments = findings.take(limit).map do |key, item|
      fingerprint = Digest::SHA256.hexdigest(JSON.generate([@head, key]))[0, 24]
      {path: item.fetch('path'), side: item.fetch('side'), line: item.fetch('line'),
       body: body(item), key: "finding-#{fingerprint}"}
    end
    noun = findings.size == 1 ? 'finding' : 'findings'
    summary = ["Witness reviewed #{@head}. #{findings.size} #{noun} at medium severity or higher."]
    findings.drop(limit).each do |_key, item|
      summary << "#{item.fetch('file')}:#{item.fetch('line')}\n#{body(item)}"
    end
    {head_sha: @head, summary: {key: "summary-#{@head}", body: summary.join("\n\n")}, comments: comments}
  end

  def run(receipts)
    changes = JSON.parse(File.read(File.join(@workspace, 'inputs', 'changes.json')))
    findings = summarize(receipts, changes)
    mode = @meta.fetch('bf.mode')
    raise "unknown review mode: #{mode}" unless %w[report post].include?(mode)
    report = File.join(@workspace, 'report.json')
    Tempfile.create('review', @workspace) do |tmp|
      tmp.write(JSON.generate(review_payload(findings)))
      tmp.flush
      File.rename(tmp.path, report)
    end
    update('bf.verdict' => findings.empty? ? 'pass' : 'changes_requested', 'bf.findings_count' => findings.size,
           'bf.review_lanes' => JSON.generate(receipts.map { |r| r.fetch('lane') }))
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
    command(ENV.fetch('GC_BIN', 'gc'), '--city', @city, '--rig', @rig, 'bd', 'update', @id,
            *fields.flat_map { |key, value| ['--set-metadata', "#{key}=#{value}"] })
  rescue RuntimeError => e
    raise WitnessInfrastructureError, e.message
  end
end
