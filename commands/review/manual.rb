require 'uri'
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

begin
  city, rigs, json = ARGV.shift(3)
  order = change = nil
  force = dry_run = false
  until ARGV.empty?
    arg = ARGV.shift
    case arg
    when '--force' then force = true
    when '--dry-run' then dry_run = true
    when '--order'
      order = ARGV.shift
      raise UsageError, 'expected a review order name' unless order && /\Areview-[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/.match?(order)
    else
      raise UsageError, 'expected one change' if change || arg.start_with?('-')
      change = arg
    end
  end
  raise UsageError, 'specify a change, or use --order NAME --dry-run' unless change || (order && dry_run && !force)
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
  result = ReviewSweep.new(city, dir, order, rigs).run(number: number, watch: watch, force: force, dry_run: dry_run)
  if json == '1'
    puts JSON.generate(result)
  else
    puts "#{result.fetch(:order)}: #{result.fetch(:status)}#{result[:reason] && ' — ' + result[:reason]}"
    result.fetch(:changes).each do |item|
      puts "##{item.fetch(:number)} #{item.fetch(:title)} #{item[:workflowId] || item.fetch(:url)}"
    end
  end
rescue UsageError => e
  warn "review: #{e.message}"
  exit 2
rescue SweepError, JSON::ParserError, ArgumentError, KeyError, SystemCallError => e
  warn "review: #{e.message}"
  exit 1
end
