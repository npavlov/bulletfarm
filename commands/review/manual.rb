require 'uri'
require 'tmpdir'
require_relative '../review-sweep/sweep'

def eligible_target(change)
  uri = URI.parse(change)
  raise UsageError, 'expected an HTTP(S) pull or merge request URL' unless
    uri.is_a?(URI::HTTP) && uri.host && !uri.userinfo
  host = uri.host.downcase
  host += ":#{uri.port}" if uri.port != uri.default_port
  github = %r{\A/([^/]+/[^/]+)/pull/([1-9][0-9]*)/?\z}.match(uri.path)
  gitlab = %r{\A/(.+)/-/merge_requests/([1-9][0-9]*)/?\z}.match(uri.path)
  match = github || gitlab
  raise UsageError, 'expected a GitHub pull request or GitLab merge request URL' unless match
  ["#{github ? 'github' : 'gitlab'}/#{host}/#{match[1].downcase}", Integer(match[2])]
rescue URI::InvalidURIError
  raise UsageError, 'invalid change URL'
end

# Previews unsaved automation settings: the same order file the save would
# write, validated by the same checker, swept as a dry run from a private
# staging directory that gc never scans. Nothing is written to the city.
def preview_settings(city, rigs, name, raw)
  settings = JSON.parse(raw)
  Dir.mktmpdir('bf-review-preview-') do |stage|
    manager = ReviewOrders.new(stage)
    path = File.join(stage, name + '.toml')
    File.write(path, manager.set_enabled(manager.settings_order(name, settings), true))
    output, status = Open3.capture2e('/bin/bash', ReviewOrders::CHECKER, 'validate', path)
    raise UsageError, output.strip.gsub(stage + '/', '') unless status.success?
    ReviewSweep.new(city, stage, name, rigs).run(number: nil, watch: nil, force: false, dry_run: true)
  end
rescue JSON::ParserError => e
  raise UsageError, "settings are not JSON: #{e.message}"
end

begin
  city, rigs, json = ARGV.shift(3)
  order = change = settings = nil
  force = full = dry_run = false
  until ARGV.empty?
    arg = ARGV.shift
    case arg
    when '--force' then force = true
    when '--full' then full = true
    when '--dry-run' then dry_run = true
    when '--order'
      order = ARGV.shift
      raise UsageError, 'expected a review order name' unless order && /\Areview-[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/.match?(order)
    when '--settings'
      settings = ARGV.shift
      raise UsageError, 'expected settings JSON' unless settings
    else
      raise UsageError, 'expected one change' if change || arg.start_with?('-')
      change = arg
    end
  end
  if settings
    raise UsageError, '--settings previews only: use --dry-run without a change, --force or --full' if change || force || full || !dry_run
  else
    raise UsageError, 'specify a change, or use --order NAME --dry-run' unless change || (order && dry_run && !force && !full)
  end
  watch = number = nil
  if change
    if /\A[1-9][0-9]*\z/.match?(change)
      raise UsageError, 'a change number requires --order NAME' unless order
      number = Integer(change)
    else
      watch, number = eligible_target(change)
    end
  end
  dir = File.join(city, 'orders')
  if settings
    result = preview_settings(city, rigs, order || 'review-preview', settings)
  else
    raise UsageError, 'no review orders in this city' unless File.directory?(dir)
    unless order
      orders = File.open(dir) do |lock|
        lock.flock(File::LOCK_SH)
        ReviewOrders.new(dir).read_orders
      end
      found = orders.find { |row| %w[forge host repository].map { |k| row.fetch(k).downcase }.join('/') == watch }
      raise UsageError, 'no order watches this repository' unless found
      order = found.fetch('name')
    end
    raise UsageError, "unknown order #{order}" unless File.file?(File.join(dir, order + '.toml'))
    result = ReviewSweep.new(city, dir, order, rigs).run(number: number, watch: watch, force: force, full: full, dry_run: dry_run)
  end
  if json == '1'
    puts JSON.generate(result)
  else
    puts "#{result.fetch(:order)}: #{result.fetch(:status)}#{result[:reason] && ' — ' + result[:reason]}"
    result.fetch(:changes).each do |item|
      puts "##{item.fetch(:number)} #{item.fetch(:title)} #{item[:runId] ? 'run ' + item[:runId] : item.fetch(:url)}"
    end
    unless result[:postsFindings].nil? || result.fetch(:changes).empty?
      puts result[:postsFindings] ? 'Findings: posted on the change by the review.' :
        "Findings: only recorded, nothing is posted on the change (the order's mode is report). " \
        'bulletfarm show RUN lists them, and bulletfarm review-fixes sends those of a run\'s own draft to rework.'
    end
    puts "Existing run: #{result[:existing].fetch(:runId)}" if result[:existing]
  end
rescue UsageError, OrderRigError => e
  warn "review: #{e.message}"
  exit 2
rescue SweepError, JSON::ParserError, ArgumentError, KeyError, SystemCallError => e
  warn "review: #{e.message}"
  exit 1
end
