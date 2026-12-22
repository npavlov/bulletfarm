require 'digest'
require 'json'
require 'open3'
require_relative '../../lib/review_anchors'

module WitnessDecisions
  module_function

  def object!(value, keys)
    raise ArgumentError, "expected fields: #{keys.join(', ')}" unless
      value.is_a?(Hash) && value.keys.sort == keys.sort
  end

  def text!(value, field)
    raise ArgumentError, "expected nonblank #{field}" unless value.is_a?(String) && /\S/.match?(value)
    value
  end

  # Preserve ordered findings (their ordinal identifies them); ignore JSON object key order.
  def canonical(value)
    case value
    when Hash then value.keys.sort.map { |key| [key, canonical(value.fetch(key))] }.to_h
    when Array then value.map { |item| canonical(item) }
    else value
    end
  end

  EARLIER = 'earlier'

  # The confirmed findings of the earlier review this one builds on. Each is a
  # candidate like a specialist's, so none can be left without a decision.
  def earlier(inputs_dir)
    path = File.join(inputs_dir, 'previous', 'findings.json')
    File.file?(path) ? JSON.parse(File.binread(path)) : []
  end

  def inputs(receipts, discussions, earlier = [])
    raise ArgumentError, 'expected a list of discussions' unless discussions.is_a?(Array)
    ids = discussions.map { |d| text!(d.fetch('id'), 'discussion ID') }
    raise ArgumentError, 'duplicate discussion ID' unless ids.uniq == ids
    candidates = {}
    lanes = receipts.map { |r| r.fetch('lane') }
    raise ArgumentError, 'duplicate specialist receipt' unless lanes.uniq == lanes
    receipts.each do |r|
      r.fetch('findings').each_with_index do |f, i|
        candidates["#{r.fetch('lane')}:#{i + 1}"] = f
      end
    end
    earlier.each_with_index { |f, i| candidates["#{EARLIER}:#{i + 1}"] = f }
    ordered = discussions.sort_by { |d| d.fetch('id') }
    bound = [receipts.sort_by { |r| r.fetch('lane') }, ordered]
    bound << earlier unless earlier.empty?
    digest = Digest::SHA256.hexdigest(JSON.generate(canonical(bound)))
    {'input_digest' => digest, 'candidates' => candidates, 'discussions' => ordered}
  end

  def proof!(proof, head, dir)
    file = proof.is_a?(Hash) && proof['source'] == 'file'
    object!(proof, file ? %w[source path line quote] : %w[source line quote])
    line = proof.fetch('line')
    quote = text!(proof.fetch('quote'), 'source excerpt')
    raise ArgumentError, 'expected an excerpt from one numbered line' unless
      line.is_a?(Integer) && line.positive? && !quote.match?(/[\r\n]/)
    if file
      path = text!(proof.fetch('path'), 'source path')
      raise ArgumentError, 'expected a repository-relative source path' if
        path.start_with?('/') || path.split('/', -1).any? { |c| ['', '.', '..'].include?(c) }
      blob, status = Open3.capture2('git', '-C', File.join(dir, 'checkout'), 'cat-file', 'blob', "#{head}:#{path}", binmode: true)
      raise ArgumentError, "source unavailable at reviewed commit: #{path}" unless status.success?
      source = blob.each_line.with_index(1).find { |_s, n| n == line }
    else
      raise ArgumentError, 'unknown proof source' unless proof['source'] == 'diff'
      source = numbered_line(File.join(dir, 'diff.patch'), line)
    end
    raise ArgumentError, 'excerpt differs from the reviewed source' unless source && source.first.include?(quote.b)
  end

  def numbered_line(path, line)
    File.open(path, 'rb') { |f| f.each_line.with_index(1).find { |_s, n| n == line } }
  end

  # An earlier finding is fixed by something that changed since: the proof is
  # an added or removed line of the diff between the two heads.
  def fix_proof!(proof, dir)
    object!(proof, %w[source line quote])
    raise ArgumentError, 'a fix is proved by a line of the changes since the earlier review' unless proof['source'] == 'changes'
    line = proof.fetch('line')
    quote = text!(proof.fetch('quote'), 'source excerpt')
    raise ArgumentError, 'expected an excerpt from one numbered line' unless
      line.is_a?(Integer) && line.positive? && !quote.match?(/[\r\n]/)
    path = File.join(dir, 'previous', 'changes.patch')
    ReviewAnchors.diff_position(File.binread(path), line)
    raise ArgumentError, 'excerpt differs from the changes since the earlier review' unless
      numbered_line(path, line).first.include?(quote.b)
  end

  # Which findings of the earlier review the record decided on, as indexes into
  # its list: for each approved finding, in the order verify returns them, the
  # ones it continues; and those that are fixed.
  def follow(record)
    refs = ->(group) { group.fetch('sources').grep(/\A#{EARLIER}:/).map { |ref| Integer(ref.split(':').last, 10) - 1 } }
    groups = record.fetch('groups')
    {'continues' => groups.select { |g| g['decision'] == 'confirmed' && approved?(g) }.map(&refs),
     'fixed' => groups.select { |g| g['decision'] == 'fixed' }.flat_map(&refs)}
  end

  def approved?(group)
    group['confidence'] == 'high' && group['severity'] != 'low'
  end

  def verify(record, review_id, head, receipts, discussions, inputs_dir:)
    raise ArgumentError, 'final review identity differs from assignment' unless record.is_a?(Hash) &&
      record['receipt'] == 'bulletfarm/review-final/v1' && record['review_id'] == review_id &&
      record['head_sha'] == head && /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/.match?(head)
    identity = %w[receipt review_id head_sha status]
    if record['status'] == 'blocked'
      object!(record, identity + %w[blocked_reason])
      raise ArgumentError, "final reviewer blocked: #{text!(record['blocked_reason'], 'blocked reason')}"
    end
    object!(record, identity + %w[input_digest groups])
    raise ArgumentError, 'expected completed final review' unless record['status'] == 'done'
    raise ArgumentError, 'specialist receipt differs from assignment' unless receipts.all? { |r|
      r['review_id'] == review_id && r['head_sha'] == head && r['status'] == 'done'
    }
    bundle = inputs(receipts, discussions, earlier(inputs_dir))
    raise ArgumentError, 'final review inputs changed' unless record['input_digest'] == bundle['input_digest']
    pending = bundle.fetch('candidates').dup
    groups = record.fetch('groups')
    raise ArgumentError, 'expected disposition groups' unless groups.is_a?(Array)
    approved = []
    groups.each do |g|
      raise ArgumentError, 'invalid disposition' unless g.is_a?(Hash)
      keys = %w[sources decision reason]
      reason = text!(g['reason'], 'independent verification')
      refs = g['sources']
      raise ArgumentError, 'empty source group' unless refs.is_a?(Array) && !refs.empty?
      sources = refs.map { |ref| pending.delete(ref) || raise(ArgumentError, "unknown or repeated candidate: #{ref}") }
      case g['decision']
      when 'dismissed'
        object!(g, keys)
      when 'fixed'
        object!(g, keys + %w[proof])
        raise ArgumentError, 'only a finding of the earlier review can be fixed' unless
          refs.all? { |ref| ref.start_with?("#{EARLIER}:") }
        fix_proof!(g['proof'], inputs_dir)
      when 'already_discussed'
        object!(g, keys + %w[discussion_id])
        raise ArgumentError, 'unknown discussion' unless discussions.any? { |d| d['id'] == g['discussion_id'] }
      when 'confirmed'
        object!(g, keys + %w[severity confidence claim impact suggested_fix proof])
        confidence, severity = g.values_at('confidence', 'severity')
        raise ArgumentError, 'invalid confidence or severity' unless %w[high medium low].include?(confidence) &&
          %w[critical high medium low].include?(severity)
        claim = text!(g['claim'], 'verified claim')
        impact = text!(g['impact'], 'concrete impact')
        fix = text!(g['suggested_fix'], 'suggested fix')
        proof!(g['proof'], head, inputs_dir)
        patch = File.binread(File.join(inputs_dir, 'diff.patch'))
        # The lines of an earlier finding may have moved: its proof says where
        # the defect is now.
        anchor = refs.first.start_with?("#{EARLIER}:") ? ReviewAnchors.proof_position(g['proof'], patch) : sources.first
        ReviewAnchors.bind_proof(g['proof'], anchor, patch)
        next unless approved?(g)
        approved << {'file' => anchor.fetch('file'), 'line' => anchor.fetch('line'), 'side' => anchor.fetch('side'),
                     'severity' => severity, 'claim' => claim, 'impact' => impact, 'confidence' => confidence,
                     'suggested_fix' => fix, 'evidence' => reason}
      else
        raise ArgumentError, 'unknown final review disposition'
      end
    end
    raise ArgumentError, "missing dispositions: #{pending.keys.join(', ')}" unless pending.empty?
    approved
  end

  # This is the only review result intended for routine downstream agent context.
  # The complete candidate set and dispositions remain in final.json for audit.
  def handoff(record, approved)
    {'receipt' => 'bulletfarm/review-handoff/v1', 'review_id' => record.fetch('review_id'),
     'head_sha' => record.fetch('head_sha'), 'input_digest' => record.fetch('input_digest'),
     'findings' => approved}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    mode, dir, review, head = ARGV
    raise ArgumentError, 'expected inputs WORKSPACE or check WORKSPACE REVIEW_ID HEAD_SHA' unless
      (mode == 'inputs' && ARGV.size == 2) || (mode == 'check' && ARGV.size == 4)
    read = ->(file) { JSON.parse(File.binread(File.join(dir, file))) }
    lanes = read.call('triage.json').fetch('lanes').map { |r| r.fetch('lane') }
    receipts = lanes.map do |id|
      raise ArgumentError, 'unexpected lane name' unless /\A[a-z][a-z-]*\z/.match?(id)
      read.call("findings/#{id}.json")
    end
    discussions = read.call('discussions.json')
    if mode == 'inputs'
      puts JSON.generate(WitnessDecisions.inputs(receipts, discussions, WitnessDecisions.earlier(File.join(dir, 'inputs'))))
    else
      WitnessDecisions.verify(read.call('final.json'), review, head, receipts, discussions, inputs_dir: File.join(dir, 'inputs'))
    end
  rescue KeyError, ArgumentError, JSON::ParserError, SystemCallError => e
    abort "Code Review final review: #{e.message}"
  end
end
