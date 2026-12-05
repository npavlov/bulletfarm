# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'open3'
require 'tmpdir'
require 'time'

class UsageError < StandardError; end
class OrderError < StandardError; end

class ReviewOrders
  PAUSED = /^# bulletfarm-auto-paused: ([^\r\n]+)$/
  RESUMED = /^# bulletfarm-review-resumed: (\S+)$/
  CHECKER = File.expand_path('../../lib/orders.sh', __dir__)
  QA_CHECKER = File.expand_path('../../lib/qa-orders.sh', __dir__)

  def initialize(dir, kind = 'review')
    raise UsageError, 'unknown order kind' unless %w[review qa].include?(kind)
    @dir = dir
    @kind = kind
    @prefix = "#{kind}-"
    @checker = kind == 'qa' ? QA_CHECKER : CHECKER
  end

  def check(*args)
    output, status = Open3.capture2('/bin/bash', @checker, *args)
    exit status.exitstatus unless status.success?
    output
  end

  def list(json, paused_only: false)
    orders = if File.directory?(@dir)
               File.open(@dir) do |lock|
                 lock.flock(File::LOCK_SH)
                 read_orders(paused_only: paused_only)
               end
             else
               []
             end
    if json
      puts JSON.generate(orders: orders)
    else
      orders.each do |o|
        puts [o['name'], o['enabled'] ? 'enabled' : 'disabled', o['forge'], o['repository'], o['pause_reason']].compact.join("\t")
      end
    end
  end

  def read_orders(paused_only: false)
    if paused_only
      return Dir.glob(File.join(@dir, "#{@prefix}*.toml")).sort.each_with_object([]) do |path, paused|
        next unless File.file?(path)
        reason = File.foreach(path).lazy.map { |line| line[PAUSED, 1] }.find(&:itself)
        next unless reason
        record = JSON.parse(check('json', path))
        paused << record.merge('pause_reason' => reason) unless record['enabled']
      end
    end

    JSON.parse(check('json-dir', @dir)).each do |record|
      next if record['enabled']
      reason = File.read(record.fetch('file'))[PAUSED, 1]
      record['pause_reason'] = reason if reason
    end
  end

  def change(action, name, args, expected: nil, pause_reason: nil)
    unless name && name.match?(/\A#{@prefix}[a-z0-9](?:[a-z0-9-]{0,55}[a-z0-9])?\z/)
      raise UsageError, "expected a #{@kind} order name (#{@prefix}...)"
    end
    options = {}
    args.each_slice(2) do |key, value|
      raise UsageError, "invalid option #{key}" unless value && !options.key?(key)
      options[key] = value
    end
    allowed = case action
              when 'create' then [%w[--file], %w[--settings], %w[--forge --repository]]
              when 'edit' then [%w[--file], %w[--settings]]
              when 'enable', 'disable', 'remove' then [[]]
              else raise UsageError, "unknown action #{action.inspect}"
              end
    raise UsageError, "invalid options for #{action}" unless allowed.include?(options.keys.sort)

    FileUtils.mkdir_p(@dir)
    File.open(@dir) do |lock|
      lock.flock(File::LOCK_EX)
      path = File.join(@dir, name + '.toml')
      exists = File.exist?(path) || File.symlink?(path)
      return false if expected && !exists
      raise OrderError, "#{name} already exists" if action == 'create' && exists
      raise OrderError, "#{name} does not exist" if action != 'create' && !exists
      if action == 'remove'
        File.unlink(path)
        return
      end

      current = File.read(path) if exists
      return false if expected && current != expected
      enabled = case action
                when 'enable' then true
                when 'edit' then JSON.parse(check('json', path)).fetch('enabled')
                else false
                end
      content = if options['--file']
                  File.read(options['--file'])
                elsif options['--settings']
                  settings_order(name, JSON.parse(options['--settings']))
                elsif action == 'create'
                  settings_order(name, { 'forge' => options.fetch('--forge'), 'repository' => options.fetch('--repository') })
                else
                  current
                end
      # gc scans only top-level TOML. Staging beneath orders/ also ensures
      # the final rename stays on the same filesystem.
      Dir.mktmpdir(".#{@kind}-stage-", @dir) do |stage|
        Dir.glob(File.join(@dir, "#{@prefix}*.toml")).each do |other|
          File.symlink(other, File.join(stage, File.basename(other))) unless other == path
        end
        candidate = File.join(stage, File.basename(path))
        File.write(candidate, content)
        check('validate', candidate)
        content = with_pause_state(content, current, action, pause_reason)
        File.write(candidate, set_enabled(content, enabled))
        check('validate-dir', stage)
        File.chmod(File.stat(path).mode & 0777, candidate) if exists
        File.rename(candidate, path)
        true
      end
    end
  end

  # The enabled flag remains the engine switch. The adjacent comments travel
  # with that exact revision, including across an atomic pause or resume.
  def with_pause_state(content, current, action, reason)
    prior = current.to_s
    resumed = prior[RESUMED, 1]
    if action == 'edit'
      reason = prior[PAUSED, 1]
    elsif action == 'enable'
      resumed = Time.now.utc.iso8601(6)
    end
    clean = content.lines.reject { |line| line.match?(PAUSED) || line.match?(RESUMED) }.join
    prefix = +''
    prefix << "# bulletfarm-auto-paused: #{reason}\n" if reason
    prefix << "# bulletfarm-review-resumed: #{resumed}\n" if resumed
    prefix + clean
  end

  # Only the server-owned order header can supply a command. All caller
  # values are TOML literals; the same checker validates file and JSON input.
  def settings_order(name, settings)
    raise UsageError, 'settings must be an object' unless settings.is_a?(Hash)
    order = { 'trigger' => 'cooldown', 'interval' => '5m', 'exec' => "gc bulletfarm #{@kind}-sweep #{name}", 'enabled' => false }
    %w[description interval timeout].each do |key|
      order[key] = settings.delete(key) if settings.key?(key)
    end
    sections = { 'order' => order, @kind => settings }
    if @kind == 'review'
      sections['review.filters'] = settings.delete('filters') || {}
      sections['review.caps'] = settings.delete('caps') || {}
    end
    sections.map do |table, fields|
      raise UsageError, "#{table} must be an object" unless fields.is_a?(Hash)
      values = fields.map do |key, value|
        raise UsageError, "invalid key in #{table}" unless key.match?(/\A[a-z_]+\z/)
        "#{key} = #{JSON.generate(value)}"
      end
      (["[#{table}]"] + values).join("\n")
    end.join("\n\n") + "\n"
  rescue JSON::GeneratorError => e
    raise UsageError, e.message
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

if $PROGRAM_NAME == __FILE__
  begin
    dir, json, action, *args = ARGV
    manager = ReviewOrders.new(dir, ENV.fetch('BF_ORDER_KIND', 'review'))
    if action == 'list'
      raise UsageError, 'expected list [--paused-only]' unless args.empty? || args == ['--paused-only']
      manager.list(json == '1', paused_only: !args.empty?)
    else
      raise UsageError, '--json is supported only by order list' if json == '1'
      manager.change(action, args.shift, args)
    end
  rescue UsageError, JSON::ParserError, SystemCallError => e
    warn "order: #{e.message}"
    exit 2
  rescue OrderError => e
    warn "order: #{e.message}"
    exit 1
  end
end
