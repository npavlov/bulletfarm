require 'json'
require_relative '../../lib/path-glob'

schema = JSON.parse(File.read(File.join(__dir__, 'receipt.schema.json')))
case ARGV.shift
when 'surfaces'
  abort 'usage: triage.rb surfaces CHANGES < CONFIRMED_PROFILE_JSON' unless ARGV.size == 1
  begin
    profile = JSON.parse(STDIN.read).fetch('surfaces')
    changes = JSON.parse(File.read(ARGV.first))
    raise ArgumentError, 'expected changed-file list' unless changes.is_a?(Array)
    paths = changes.flat_map { |row| [row.fetch('path'), row.fetch('old_path')] }.uniq
    result = paths.map do |path|
      raise ArgumentError, "invalid changed path: #{path.inspect}" unless path.is_a?(String) &&
        !path.empty? && !path.start_with?('/') && (path.split('/') & %w[. ..]).empty?
      {path: path, surfaces: profile.keys.select { |area| profile.fetch(area).any? { |glob| bf_path_matches?(glob, path) } }}
    end
    puts JSON.generate(result)
  rescue JSON::ParserError, KeyError, TypeError, ArgumentError, SystemCallError => e
    abort "triage: #{e.message}"
  end
when 'check'
  abort 'usage: triage.rb check RECEIPT REVIEW_ID HEAD_SHA' unless ARGV.size == 3
  file, review, head = ARGV
  begin
    r = JSON.parse(File.read(file))
    abort 'triage: invalid review identity' unless r.is_a?(Hash) && !review.empty? &&
      r['receipt'] == schema.fetch('$id') && r['review_id'] == review && r['head_sha'] == head && /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/.match?(head)
    common = %w[receipt review_id head_sha status]
    if r['status'] == 'blocked'
      abort 'triage: blocked receipt requires a reason' unless (r.keys - common == ['blocked_reason']) &&
        r['blocked_reason'].is_a?(String) && !r['blocked_reason'].strip.empty?
      exit 0
    end
    tiers = {'trivial' => 'cheap', 'ordinary' => 'standard', 'high' => 'strong'}
    abort 'triage: invalid risk or tier' unless r['status'] == 'done' && (r.keys - common).sort == %w[contracts lanes risk tier] &&
      tiers.key?(r['risk']) && r['tier'] == tiers.fetch(r['risk'])
    lanes = r['lanes']
    ids = schema.fetch('properties').fetch('lanes').fetch('items').fetch('properties').fetch('lane').fetch('enum')
    abort 'triage: expected selected lanes' unless lanes.is_a?(Array) && lanes.size.between?(1, ids.size)
    abort 'triage: a trivial review has one cheap lane' if r['risk'] == 'trivial' && lanes.size != 1
    valid = lanes.all? do |row|
      row.is_a?(Hash) && row.keys.sort == %w[lane reason] && ids.include?(row['lane']) &&
        row['reason'].is_a?(String) && !row['reason'].strip.empty?
    end
    abort 'triage: expected distinct known lanes with reasons' unless valid && lanes.map { |row| row['lane'] }.uniq.size == lanes.size
    # A message or API contract between components whose producer or consumer
    # changed puts both ends' error paths in the correctness lane's scope.
    contract = schema.fetch('properties').fetch('contracts')
    contracts = r['contracts']
    abort 'triage: expected a contracts list' unless contracts.is_a?(Array) && contracts.size <= contract.fetch('maxItems')
    kinds = contract.fetch('items').fetch('properties').fetch('kind').fetch('enum')
    fields = contract.fetch('items').fetch('required')
    abort 'triage: expected contracts with kind, producer, consumer and change' unless contracts.all? do |row|
      row.is_a?(Hash) && row.keys.sort == fields.sort && kinds.include?(row['kind']) &&
        (fields - ['kind']).all? { |key| row[key].is_a?(String) && !row[key].strip.empty? }
    end
    abort 'triage: a changed contract between components needs the correctness lane' unless contracts.empty? ||
      lanes.any? { |row| row['lane'] == 'correctness' }
  rescue JSON::ParserError, SystemCallError => e
    abort "triage: #{e.message}"
  end
else
  abort 'usage: triage.rb surfaces|check ...'
end
