# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'open3'
require 'tmpdir'
require 'time'
require_relative '../../lib/sweep-log'

class UsageError < StandardError; end
class OrderError < StandardError; end
# The order names no rig it can run in: a setting the operator must fix.
class OrderRigError < OrderError; end

# The rig an automation runs in. Saving an order names its rig: one without a
# rig is pinned to the city's only rig, so binding a second rig later does not
# leave it ambiguous. An older order that names none still runs while the
# city has exactly one rig.
module OrderRig
  NAME = /\A[A-Za-z0-9][A-Za-z0-9_-]*\z/

  # Bound rig names from bf_site_rigs output ("name<TAB>path" lines).
  def self.names(text)
    text.to_s.lines.map { |line| line.chomp.split("\t", 2).first.to_s }.reject(&:empty?)
  end

  # nil when an order with this rig setting can run, else what to fix.
  def self.problem(rig, rigs)
    rig = rig.to_s
    return 'no rig is bound in this city' if rigs.empty?
    if rig.empty?
      return nil if rigs.one?
      return "it names no rig and this city has more than one (#{rigs.join(', ')}): edit it and choose its rig"
    end
    return nil if rigs.include?(rig)
    "no rig named #{rig} is bound in this city (bound: #{rigs.join(', ')})"
  end

  # The rig the order runs in, or OrderRigError naming the setting to fix.
  def self.resolve(rig, rigs)
    reason = problem(rig, rigs)
    raise OrderRigError, reason if reason
    rig.to_s.empty? ? rigs.first : rig.to_s
  end
end

class ReviewOrders
  PAUSED = /^# bulletfarm-auto-paused: ([^\r\n]+)$/
  RESUMED = /^# bulletfarm-review-resumed: (\S+)$/
  CHECKER = File.expand_path('../../lib/orders.sh', __dir__)
  QA_CHECKER = File.expand_path('../../lib/qa-orders.sh', __dir__)

  # rigs: the city's bound rig names. Given, saving and enabling check the
  # order's rig against them and list reports an order that cannot run.
  def initialize(dir, kind = 'review', rigs: nil)
    raise UsageError, 'unknown order kind' unless %w[review qa].include?(kind)
    @dir = dir
    @kind = kind
    @prefix = "#{kind}-"
    @checker = kind == 'qa' ? QA_CHECKER : CHECKER
    @rigs = rigs
  end

  # The checker's errors name the file the operator wrote, never the private
  # staging directory a change is validated in.
  def check(*args, stage: nil)
    output, error, status = Open3.capture3('/bin/bash', @checker, *args)
    $stderr.write(stage ? error.gsub(stage + '/', '') : error)
    exit status.exitstatus unless status.success?
    output
  end

  # Every order, as list prints them. The paused banner polls the paused ones
  # and needs no last check.
  def orders(paused_only: false)
    return [] unless File.directory?(@dir)
    File.open(@dir) do |lock|
      lock.flock(File::LOCK_SH)
      found = read_orders(paused_only: paused_only)
      paused_only ? found : found.each { |order| add_last_check(order) }
    end
  end

  def add_last_check(order)
    check = SweepLog.new(File.dirname(@dir), order.fetch('name'), SweepLog.watch(order)).read
    order['lastCheck'] = check if check
  end

  def list(json, paused_only: false)
    found = orders(paused_only: paused_only)
    if json
      puts JSON.generate(orders: found)
    else
      found.each do |o|
        puts [o['name'], o['enabled'] ? 'enabled' : 'disabled', o['forge'], o['repository'], o['pause_reason'],
              (SweepLog.describe(o['lastCheck']) unless paused_only)].compact.join("\t")
      end
    end
  end

  # One order's settings and its last check.
  def show(name, json)
    order = orders.find { |row| row['name'] == name }
    raise OrderError, "#{name} does not exist" unless order
    return puts(JSON.generate(order)) if json
    order.each do |key, value|
      next if key == 'lastCheck' || value.to_s.empty?
      puts "#{key}: #{value.is_a?(String) ? value : JSON.generate(value)}"
    end
    puts "last check: #{SweepLog.describe(order['lastCheck'])}"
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
      if checks_rigs? && (problem = OrderRig.problem(record['rig'], @rigs))
        record['problem'] = "#{problem[0].upcase}#{problem[1..]}."
      end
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
        forget_checks(name)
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
      saved = install(path, exists) do |candidate, stage|
        File.write(candidate, content)
        check('validate', candidate, stage: stage)
        content = with_rig(name, candidate, content, stage) if %w[create edit enable].include?(action)
        content = with_pause_state(content, current, action, pause_reason)
        set_enabled(content, enabled)
      end
      # A new order does not inherit the last check of a removed one.
      forget_checks(name) if action == 'create'
      saved
    end
  end

  # Drops the recorded checks of NAME and of orders whose file was removed
  # or renamed by hand, of either kind.
  def forget_checks(name)
    SweepLog.forget(File.dirname(@dir), name, Dir.glob(File.join(@dir, '*.toml')).map { |path| File.basename(path, '.toml') })
  end

  # Pins every order of this kind that names no rig to RIG, each validated
  # with every other order and renamed into place. Run before a city gains
  # its second rig, while RIG is the only one they can mean.
  def pin_rig(rig)
    raise UsageError, "invalid rig name #{rig.inspect}" unless OrderRig::NAME.match?(rig.to_s)
    return [] unless File.directory?(@dir)
    File.open(@dir) do |lock|
      lock.flock(File::LOCK_EX)
      Dir.glob(File.join(@dir, "#{@prefix}*.toml")).sort.map do |path|
        next if File.symlink?(path) || !File.file?(path)
        next unless JSON.parse(check('json', path)).fetch('rig').to_s.empty?
        current = File.read(path)
        install(path, true) { set_rig(current, rig) }
        File.basename(path, '.toml')
      end.compact
    end
  end

  # Writes a change through a private staging directory: the block returns
  # the new content of the candidate, which is validated with every other
  # order of this kind before it is renamed over PATH. Call with the
  # directory lock held. gc scans only top-level TOML. Staging beneath
  # orders/ also ensures the final rename stays on the same filesystem.
  def install(path, exists)
    Dir.mktmpdir(".#{@kind}-stage-", @dir) do |stage|
      Dir.glob(File.join(@dir, "#{@prefix}*.toml")).each do |other|
        File.symlink(other, File.join(stage, File.basename(other))) unless other == path
      end
      candidate = File.join(stage, File.basename(path))
      content = yield candidate, stage
      File.write(candidate, content)
      check('validate-dir', stage, stage: stage)
      File.chmod(File.stat(path).mode & 0777, candidate) if exists
      File.rename(candidate, path)
      true
    end
  end

  def checks_rigs?
    @rigs && !@rigs.empty?
  end

  # The order's content naming the rig it runs in. One that names none is
  # pinned to the city's only rig; one that cannot run is refused.
  def with_rig(name, candidate, content, stage)
    return content unless checks_rigs?
    rig = JSON.parse(check('json', candidate, stage: stage)).fetch('rig').to_s
    reason = OrderRig.problem(rig, @rigs)
    raise OrderRigError, "#{name}: #{reason}" if reason
    rig.empty? ? set_rig(content, @rigs.first) : content
  end

  # CONTENT with its [review] or [qa] table's rig set to RIG.
  def set_rig(content, rig)
    raise UsageError, "invalid rig name #{rig.inspect}" unless OrderRig::NAME.match?(rig.to_s)
    table = false
    content.lines.map do |line|
      if line =~ /^\s*\[\s*([\w.]+)\s*\]/
        table = Regexp.last_match(1) == @kind
        table ? "#{line.chomp}\nrig = #{JSON.generate(rig)}\n" : line
      elsif table && line =~ /^\s*rig\s*=/
        ''
      else
        line
      end
    end.join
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
    # The run scripts pass the city's bound rigs (bf_site_rigs output).
    rigs = ENV.key?('BF_ORDER_RIGS') ? OrderRig.names(ENV['BF_ORDER_RIGS']) : nil
    manager = ReviewOrders.new(dir, ENV.fetch('BF_ORDER_KIND', 'review'), rigs: rigs)
    if action == 'list'
      raise UsageError, 'expected list [--paused-only]' unless args.empty? || args == ['--paused-only']
      manager.list(json == '1', paused_only: !args.empty?)
    elsif action == 'show'
      raise UsageError, 'expected show NAME' unless args.size == 1
      manager.show(args.first, json == '1')
    else
      raise UsageError, '--json is supported only by order list and show' if json == '1'
      manager.change(action, args.shift, args)
    end
  rescue UsageError, OrderRigError, JSON::ParserError, SystemCallError => e
    warn "order: #{e.message}"
    exit 2
  rescue OrderError => e
    warn "order: #{e.message}"
    exit 1
  end
end
