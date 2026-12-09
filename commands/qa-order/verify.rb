# frozen_string_literal: true

# bulletfarm qa-order verify: a dry run of one AI Manual QA automation, saved
# or not yet saved. It lists the open changes in the watched repository and
# says which the next sweep would start QA on and why it would skip the rest.
# Nothing is started, recorded or written to the forge.
require 'tmpdir'
require_relative '../qa-sweep/sweep'
require_relative '../order/manage'

NAME = /\Aqa-[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/

def watch_key(order)
  %w[forge host repository].map { |key| order.fetch(key).to_s.downcase }.join('/')
end

# Unsaved settings: the file a save would write, checked by the same checker
# and assessed from a private staging directory gc never scans. The saved
# order's observations count only while it watches the same repository.
def preview_settings(city, rigs, dir, name, raw)
  settings = JSON.parse(raw)
  manager = ReviewOrders.new(dir, 'qa')
  saved_path = File.join(dir, name + '.toml')
  saved = File.file?(saved_path) ? JSON.parse(manager.check('json', saved_path)) : nil
  Dir.mktmpdir('bf-qa-preview-') do |stage|
    path = File.join(stage, name + '.toml')
    File.write(path, manager.set_enabled(manager.settings_order(name, settings), saved ? saved.fetch('enabled') : false))
    output, status = Open3.capture2e('/bin/bash', ReviewOrders::QA_CHECKER, 'json', path)
    raise UsageError, output.strip.gsub(stage + '/', '') unless status.success?
    observed = saved && watch_key(saved) == watch_key(JSON.parse(output))
    QASweep.new(city, stage, name, rigs).preview(path, observed: observed ? true : false)
  end
rescue JSON::ParserError => e
  raise UsageError, "settings are not JSON: #{e.message}"
end

def print_text(result)
  puts "#{result.fetch(:order)}: #{result.fetch(:message)}"
  result.fetch(:changes).each do |item|
    puts [item.fetch(:decision), "##{item.fetch(:number)}", item.fetch(:title), item.fetch(:detail)].join("\t")
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rigs, json, name, *args = ARGV
    raise UsageError, 'usage: qa-order verify qa-NAME [--settings JSON]' unless name && NAME.match?(name)
    settings = nil
    unless args.empty?
      raise UsageError, 'usage: qa-order verify qa-NAME [--settings JSON]' unless args.size == 2 && args.first == '--settings'
      settings = args.last
    end
    dir = File.join(city, 'orders')
    result = if settings
               preview_settings(city, rigs, dir, name, settings)
             else
               path = File.join(dir, name + '.toml')
               raise UsageError, "no QA automation named #{name}" unless File.file?(path)
               QASweep.new(city, dir, name, rigs).preview(path)
             end
    json == '1' ? puts(JSON.generate(result)) : print_text(result)
  rescue UsageError, QAOrderRigError => e
    warn "qa-order: #{e.message}"
    exit 2
  rescue QASweepError, JSON::ParserError, ArgumentError, KeyError, TypeError, SystemCallError => e
    warn "qa-order: #{e.message}"
    exit 1
  end
end
