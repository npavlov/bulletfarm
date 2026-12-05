#!/usr/bin/env ruby
# Persistent local rig double for the QA order sweep contract test.
require 'json'
state_path = ENV.fetch('BF_QA_SWEEP_STATE')
data = JSON.parse(File.read(state_path))
args = ARGV.dup
raise 'missing city' unless args.shift == '--city'
args.shift
raise 'missing rig' unless args.shift == '--rig' && args.shift == 'demo'
case args.shift
when 'bd'
  raise 'only list is needed' unless args.shift == 'list'
  rows = data.fetch('features') + data.fetch('runs')
  args.each_with_index do |value, index|
    next unless value == '--metadata-field'
    key, expected = args.fetch(index + 1).split('=', 2)
    rows = rows.select { |row| row.fetch('metadata', {})[key].to_s == expected }
  end
  puts JSON.generate(rows)
when 'bulletfarm'
  raise 'wrong QA invocation' unless args.shift == 'qa'
  raise 'simulated dispatch failure' if ENV['BF_QA_DISPATCH_FAIL'] == '1'
  source = args.shift
  feature = data.fetch('features').find { |row| row['id'] == source }
  raise 'unknown source' unless feature
  id = "qa-run-#{data.fetch('runs').length + 1}"
  metadata = {'bf.qa_source'=>source, 'bf.qa_head'=>feature.dig('metadata', 'bf.published_head'),
              'bf.qa_order'=>ENV.fetch('BF_QA_AUTOMATION'), 'bf.qa_change_number'=>ENV.fetch('BF_QA_CHANGE_NUMBER'),
              'bf.qa_change_url'=>ENV.fetch('BF_QA_CHANGE_URL')}
  data.fetch('runs') << {'id'=>id, 'status'=>'open', 'metadata'=>metadata}
  data['invocations'] ||= []
  data['invocations'] << {'source'=>source, 'environment'=>ENV.to_h.select { |key, _| key.start_with?('BF_QA_') }}
  puts JSON.generate(qaRunId: id)
else
  raise "unexpected invocation #{args.inspect}"
end
File.write(state_path, JSON.generate(data))
