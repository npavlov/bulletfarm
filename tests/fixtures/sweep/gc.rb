#!/usr/bin/env ruby
# Minimal persistent rig store and formula cook for a sweep contract test.
require 'json'
require 'time'
state = ENV.fetch('BF_SWEEP_STATE')
data = File.exist?(state) ? JSON.parse(File.read(state)) : { 'sources' => [], 'roots' => [] }
args = ARGV.dup
raise "missing city" unless args.shift == '--city'
args.shift
if args.shift == 'bd'
  raise 'missing rig' unless args.shift == '--rig' && args.shift == 'demo'
  case args.shift
  when 'list'
    filter = args[args.index('--metadata-field') + 1]
    key, value = filter.split('=', 2)
    puts JSON.generate((data['sources'] + data['roots']).select { |r| r.fetch('metadata')[key] == value })
  when 'create'
    id = "demo-#{data['sources'].size + 1}"
    data['sources'] << { 'id' => id, 'status' => 'in_progress', 'metadata' => JSON.parse(args.fetch(args.index('--metadata') + 1)) }
    puts id
  when 'update'
    id = args.shift
    row = data['sources'].find { |r| r['id'] == id }
    args.each_slice(2) do |flag, value|
      if flag == '--status'
        row['status'] = value
        # bd stamps the close time, as a live store does.
        row['closed_at'] = Time.now.utc.iso8601 if value == 'closed'
      elsif flag == '--set-metadata'
        k, v = value.split('=', 2)
        # bd 1.3.4 refuses keys outside this pattern; the fake must too.
        raise %(validation failed: invalid metadata key "#{k}") unless k =~ /\A[a-zA-Z_][a-zA-Z0-9_.\/]*\z/
        row['metadata'][k] = v
      else
        raise "unknown flag #{flag}"
      end
    end
  else raise 'unknown beads operation'
  end
else
  raise 'wrong cook route' unless args.shift(4) == %w[demo formula cook bulletfarm-review]
  abort 'review formula unavailable' if ENV['BF_SWEEP_COOK_FAIL'] == '1'
  source = args.fetch(args.index('--attach') + 1)
  raise 'wrong input' unless args.include?("review_bead=#{source}")
  id = "demo-root-#{source}"
  data['roots'] << { 'id' => id, 'status' => 'open', 'metadata' => { 'gc.kind' => 'workflow', 'gc.var.review_bead' => source } }
  puts JSON.generate(ok: true, root_id: id)
end
File.write(state, JSON.generate(data))
