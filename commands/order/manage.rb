# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'open3'
require 'tmpdir'

class UsageError < StandardError; end
class OrderError < StandardError; end

class ReviewOrders
  CHECKER = File.expand_path('../../lib/orders.sh', __dir__)

  def initialize(dir)
    @dir = dir
  end

  def check(*args)
    output, status = Open3.capture2('/bin/bash', CHECKER, *args)
    exit status.exitstatus unless status.success?
    output
  end

  def list(json)
    orders = if File.directory?(@dir)
               File.open(@dir) do |lock|
                 lock.flock(File::LOCK_SH)
                 read_orders
               end
             else
               []
             end
    if json
      puts JSON.generate(orders: orders)
    else
      orders.each do |o|
        puts [o['name'], o['enabled'] ? 'enabled' : 'disabled', o['forge'], o['repository']].join("\t")
      end
    end
  end

  def read_orders
    check('validate-dir', @dir)
    Dir.glob(File.join(@dir, 'review-*.toml')).sort.map do |path|
      JSON.parse(check('json', path))
    end
  end

  def change(action, name, args)
    unless name && name.match?(/\Areview-[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/)
      raise UsageError, 'expected a review order name (review-...)'
    end
    options = {}
    args.each_slice(2) do |key, value|
      raise UsageError, "invalid option #{key}" unless value && !options.key?(key)
      options[key] = value
    end
    allowed = case action
              when 'create' then [%w[--file], %w[--forge --repository]]
              when 'edit' then [%w[--file]]
              when 'enable', 'disable', 'remove' then [[]]
              else raise UsageError, "unknown action #{action.inspect}"
              end
    raise UsageError, "invalid options for #{action}" unless allowed.include?(options.keys.sort)

    FileUtils.mkdir_p(@dir)
    File.open(@dir) do |lock|
      lock.flock(File::LOCK_EX)
      path = File.join(@dir, name + '.toml')
      exists = File.exist?(path) || File.symlink?(path)
      raise OrderError, "#{name} already exists" if action == 'create' && exists
      raise OrderError, "#{name} does not exist" if action != 'create' && !exists
      if action == 'remove'
        File.unlink(path)
        return
      end

      current = File.read(path) if exists
      enabled = case action
                when 'enable' then true
                when 'edit' then JSON.parse(check('json', path)).fetch('enabled')
                else false
                end
      content = if options['--file']
                  File.read(options['--file'])
                elsif action == 'create'
                  basic_order(name, options)
                else
                  current
                end
      # gc scans only top-level TOML. Staging beneath orders/ also ensures
      # the final rename stays on the same filesystem.
      Dir.mktmpdir('.review-stage-', @dir) do |stage|
        Dir.glob(File.join(@dir, 'review-*.toml')).each do |other|
          File.symlink(other, File.join(stage, File.basename(other))) unless other == path
        end
        candidate = File.join(stage, File.basename(path))
        File.write(candidate, content)
        check('validate', candidate)
        File.write(candidate, set_enabled(content, enabled))
        check('validate-dir', stage)
        File.chmod(File.stat(path).mode & 0777, candidate) if exists
        File.rename(candidate, path)
      end
    end
  end

  def basic_order(name, options)
    <<~TOML
      [order]
      trigger = "cooldown"
      interval = "5m"
      exec = "gc bulletfarm review-sweep #{name}"
      enabled = false

      [review]
      forge = #{JSON.generate(options.fetch('--forge'))}
      repository = #{JSON.generate(options.fetch('--repository'))}
    TOML
  end

  def set_enabled(content, value)
    order = false
    content.lines.map do |line|
      if line =~ /^\s*\[\s*([\w.]+)\s*\]/
        order = Regexp.last_match(1) == 'order'
        order ? "#{line.chomp}\nenabled = #{value}\n" : line
      elsif order && line =~ /^\s*enabled\s*=/
        ''
      else
        line
      end
    end.join
  end
end

begin
  dir, json, action, *args = ARGV
  manager = ReviewOrders.new(dir)
  if action == 'list' && args.empty?
    manager.list(json == '1')
  else
    raise UsageError, '--json is supported only by order list' if json == '1'
    manager.change(action, args.shift, args)
  end
rescue UsageError, SystemCallError => e
  warn "order: #{e.message}"
  exit 2
rescue OrderError => e
  warn "order: #{e.message}"
  exit 1
end
