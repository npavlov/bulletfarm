# The gate invokes this against each selected lane and the immutable review
# identity. Valid blocked receipts can then stop the step without a retry.
require 'json'

abort 'usage: check.rb RECEIPT REVIEW_ID HEAD_SHA LANE' unless ARGV.size == 4
file, review_id, head, lane = ARGV
def nonblank?(value)
  value.is_a?(String) && !value.strip.empty?
end

begin
  schema = JSON.parse(File.read(File.join(__dir__, 'receipt.schema.json')))
  fields = schema.fetch('properties')
  receipt = JSON.parse(File.read(file))
  abort 'review: expected a receipt object' unless receipt.is_a?(Hash)
  abort 'review: invalid receipt identity, head or lane' unless nonblank?(review_id) &&
    /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/.match?(head) && fields['lane']['enum'].include?(lane) &&
    receipt.values_at('receipt', 'review_id', 'head_sha', 'lane') == [schema['$id'], review_id, head, lane]
  common = schema.fetch('required')
  case receipt['status']
  when 'blocked'
    abort 'review: blocked receipt requires a reason' unless (receipt.keys - common) == ['blocked_reason'] &&
      nonblank?(receipt['blocked_reason'])
  when 'done'
    findings = receipt['findings']
    abort 'review: expected a findings array' unless (receipt.keys - common) == ['findings'] && findings.is_a?(Array)
    item = fields.fetch('findings').fetch('items')
    props = item.fetch('properties')
    findings.each_with_index do |finding, i|
      error = "review: finding #{i + 1}"
      abort "#{error} has missing or unknown fields" unless finding.is_a?(Hash) && finding.keys.sort == item.fetch('required').sort
      path = finding['file']
      abort "#{error} needs a repository-relative file" unless nonblank?(path) && !path.include?("\0") &&
        !path.start_with?('/') && (path.split('/', -1) & ['', '.', '..']).empty?
      abort "#{error} needs a positive line" unless finding['line'].is_a?(Integer) && finding['line'].positive?
      %w[side severity].each do |key|
        abort "#{error} has invalid #{key}" unless props[key]['enum'].include?(finding[key])
      end
      %w[claim impact evidence suggested_fix].each do |key|
        abort "#{error} requires #{key}" unless nonblank?(finding[key])
      end
    end
  else
    abort 'review: expected done or blocked'
  end
rescue JSON::ParserError, SystemCallError => e
  abort "review: #{e.message}"
end
