# frozen_string_literal: true

require 'json'
require 'open3'
require 'set'
require 'fileutils'
require 'shellwords'
require 'tempfile'
require_relative '../order/manage'

class SweepError < StandardError; end
class PauseReviewOrder < StandardError; end

class ReviewSweep
  LIB = File.expand_path('../../lib', __dir__)

  # Reviews this sweep started: {number:, runId:}. Quiet suppresses the per-review lines.
  attr_reader :started
  attr_accessor :quiet

  def initialize(city, directory, name, rigs)
    @city, @directory, @name = city, directory, name
    @rigs = rigs.lines.map { |line| line.chomp.split("\t", 2).first }
    @gc = ENV.fetch('GC_BIN', 'gc')
    @started = []
  end

  def command(*args)
    output, status = Open3.capture2(*args)
    raise SweepError, "#{File.basename(args.first)} #{args[1]} exited #{status.exitstatus}" unless status.success?
    output
  end

  def run(intent = nil)
    # Order writers take an exclusive directory lock then validate and rename.
    # Readers can sweep distinct orders concurrently. The file lock prevents
    # scheduled and manual sweeps for the same watch from overbooking slots.
    File.open(@directory) do |dir|
      dir.flock(File::LOCK_SH)
      path = File.join(@directory, @name + '.toml')
      File.open(path) do |lock|
        unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          return intent ? result('skipped', [], 'A sweep is already running.') : 'already sweeping'
        end
        @revision = lock.read
        @since = Time.iso8601(@revision[ReviewOrders::RESUMED, 1]) if @revision.match?(ReviewOrders::RESUMED)
        @order = JSON.parse(command('/bin/bash', File.join(LIB, 'orders.sh'), 'json', path))
        return 'disabled' unless intent || @order.fetch('enabled')
        reason = OrderRig.problem(@order.fetch('rig'), @rigs)
        raise OrderRigError, "#{@name}: #{reason}" if reason
        @rig = OrderRig.resolve(@order.fetch('rig'), @rigs)
        @watch = %w[forge host repository].map { |key| @order.fetch(key).downcase }.join('/')
        intent ? manual_review(intent) : sweep
      end
    end
  rescue PauseReviewOrder => e
    # Upgrade to the writer's lock after releasing both read locks. An edit
    # that won this race supersedes the old snapshot and must be preserved.
    paused = ReviewOrders.new(@directory).change('disable', @name, [], expected: @revision, pause_reason: e.message)
    paused ? "paused: #{e.message}" : 'order changed during pause'
  end

  def beads(*args)
    command(@gc, '--city', @city, 'bd', '--rig', @rig, *args)
  end

  def forge(*args)
    JSON.parse(command('/bin/bash', File.join(LIB, 'forge.sh'), '--forge', @order.fetch('forge'),
                       '--repo', @order.fetch('repository'), '--host', @order.fetch('host'), *args))
  end

  # The source bead reserves the PR before a cook. The attachment edge and
  # root verdict are durable even if this process dies before printing success.
  def reviews(reconcile: true)
    rows = JSON.parse(beads('list', '--metadata-field', "bf.review_watch=#{@watch}",
                            '--all', '--limit', '0', '--json'))
    @outcomes = []
    completed, active, pending = Set.new, Set.new, {}
    @canceled_heads = Set.new
    rows.each do |row|
      id = row.fetch('id')
      meta = row.fetch('metadata')
      number = Integer(meta.fetch('bf.change_number'))
      if row.fetch('status') == 'closed'
        outcome = meta['bf.review_outcome']
        record_outcome(row['id'], outcome, meta['bf.review_finished_at'] || row['closed_at'])
        completed.add(number) if outcome == 'pass'
        @canceled_heads << [number, meta['bf.head_sha']] if %w[cancel canceled].include?(outcome)
        next
      end
      # gc stamps every formula input onto its root when inserting it. This
      # also finds a workflow if the cook was interrupted before its reply.
      root = review_root(id)
      if root.nil?
        pending[number] = id
      elsif root.fetch('status') != 'closed'
        active.add(number)
      else
        outcome = root.fetch('metadata').fetch('gc.outcome', 'fail')
        if reconcile
          finish_attempt(id, outcome, root['closed_at'], root.fetch('id'))
        else
          record_outcome(id, outcome, root['closed_at'])
        end
        completed.add(number) if outcome == 'pass'
      end
    end
    [completed, active, pending]
  end

  def review_root(id)
    roots = JSON.parse(beads('list', '--metadata-field', "gc.var.review_bead=#{id}",
                             '--metadata-field', 'gc.kind=workflow', '--include-ephemeral',
                             '--all', '--limit', '0', '--json'))
    raise SweepError, "multiple review roots for #{id}" if roots.size > 1
    roots.first
  end

  def finish_attempt(id, outcome, finished, root_id = nil)
    finished ||= Time.now.utc.iso8601(6)
    args = ['update', id, '--status', 'closed', '--set-metadata', "bf.review_outcome=#{outcome}",
            '--set-metadata', "bf.review_finished_at=#{finished}"]
    args.concat(['--set-metadata', "bf.workflow_id=#{root_id}"]) if root_id
    beads(*args)
    record_outcome(id, outcome, finished)
  end

  def record_outcome(id, outcome, timestamp)
    return unless timestamp && %w[fail pass].include?(outcome)
    time = Time.iso8601(timestamp)
    @outcomes << [time, id, outcome] unless @since && time <= @since
  end

  def pause_if_needed
    cap = @order.fetch('caps').fetch('pause_after_failures')
    return if cap.zero?
    failures = @outcomes.sort.reverse_each.take_while { |_, _, outcome| outcome == 'fail' }.size
    raise PauseReviewOrder, "#{failures} consecutive review failures" if failures >= cap
  end

  def matches?(pr)
    f = @order.fetch('filters')
    return false unless pr.fetch('state') == 'open'
    return false if f.fetch('skip_drafts') && pr.fetch('draft')
    return false if f.fetch('max_changed_lines').positive? && pr.fetch('changed_lines') > f['max_changed_lines']
    authors = f.fetch('authors').map(&:downcase)
    return false unless authors.empty? || authors.include?(pr.fetch('author').downcase)
    labels = pr.fetch('labels').map(&:downcase)
    return false if labels.include?(@order.fetch('reviewed_label').downcase)
    needed = f.fetch('labels_include').map(&:downcase)
    return false unless needed.empty? || !(needed & labels).empty?
    return false unless (f.fetch('labels_exclude').map(&:downcase) & labels).empty?
    branches = f.fetch('target_branches')
    return false unless branches.empty? || branches.any? { |p| glob?(p, pr.fetch('target_branch')) }
    paths = f.fetch('paths')
    return true if paths.empty?
    forge('changed-paths', pr.fetch('number').to_s).any? do |file|
      paths.any? { |p| glob?(p, file.fetch('path')) || glob?(p, file.fetch('old_path')) }
    end
  end

  def glob?(pattern, value)
    File.fnmatch?(pattern, value, File::FNM_DOTMATCH)
  end

  # Gas City runs a check in a stripped environment. Bind the trusted pack,
  # city, and precise rig store in a local, atomically installed executable.
  def gate_script
    dir = File.join(@city, '.gc', 'bulletfarm', 'review-gates')
    FileUtils.mkdir_p(dir, mode: 0700)
    target = File.join(dir, @rig + '.sh')
    Tempfile.create('gate', dir) do |tmp|
      args = [RbConfig.ruby, '--disable-gems', File.join(__dir__, 'check.rb'), @city, @rig]
      tmp.write("#!/bin/sh\nexec #{args.shelljoin}\n")
      tmp.flush
      tmp.chmod(0700)
      File.rename(tmp.path, target)
    end
    target
  end

  def dispatch(pr, pending)
    number = pr.fetch('number')
    id = pending[number]
    unless id
      metadata = { 'bf.review_watch' => @watch, 'bf.order_name' => @name, 'bf.change_number' => number,
                   'bf.head_sha' => pr.fetch('head_sha'), 'bf.max_inline_comments' => @order.fetch('caps').fetch('max_inline_comments') }
      %w[forge host repository mode reviewed_label].each { |key| metadata["bf.#{key}"] = @order.fetch(key) }
      id = beads('create', "Code Review #{@order.fetch('repository')} ##{number}", '--silent',
                 '--status', 'in_progress', '--description', 'Source of a Code Review workflow.',
                 '--metadata', JSON.generate(metadata)).strip
      raise SweepError, 'no review bead ID from gc bd create' unless id.match?(/\A[\w.-]+\z/)
    end
    begin
      workspace = File.join(@city, '.gc', 'bulletfarm', 'reviews', @rig, id)
      FileUtils.mkdir_p(File.join(workspace, 'findings'), mode: 0700)
      out = JSON.parse(command(@gc, '--city', @city, '--rig', @rig, 'formula', 'cook', 'bulletfarm-review',
                               '--attach', id, '--var', "review_bead=#{id}", '--var', "rig=#{@rig}", '--var', "workspace=#{workspace}",
                               '--var', "gate=#{gate_script}", '--json'))
      raise SweepError, 'gc did not return a review workflow root' if !out['ok'] || out['root_id'].to_s.empty?
    rescue SweepError, JSON::ParserError
      # A lost response can hide a successful dispatch. Consult the rig store
      # before recording a failed attempt or allowing another one next sweep.
      unless review_root(id)
        finish_attempt(id, 'fail', nil)
        pause_if_needed
      end
      raise
    end
    summary(pr).merge(workflowId: out.fetch('root_id'), beadId: id)
  end

  def summary(pr)
    {number: pr.fetch('number'), title: pr.fetch('title'), url: pr.fetch('url'), headSha: pr.fetch('head_sha')}
  end

  def result(status, changes, reason = nil)
    output = {order: @name, status: status, changes: changes}
    output[:reason] = reason if reason
    output
  end

  def manual_review(intent)
    if intent[:watch] && intent[:watch] != @watch
      raise UsageError, 'order does not watch the change repository'
    end
    number, preview = intent.values_at(:number, :dry_run)
    if !number && !@order.fetch('enabled')
      return result('skipped', [], 'The order is disabled.')
    end
    completed, active, pending = reviews(reconcile: !preview)
    slots = @order.fetch('caps').fetch('max_parallel_reviews') - active.size
    return result('skipped', [], 'This change is already being reviewed.') if active.include?(number)
    return result('skipped', [], 'The order has reached its parallel review limit.') if slots <= 0
    if number
      pr = forge('get-pr', number.to_s)
      return result('skipped', [], 'The change is closed.') unless pr.fetch('state') == 'open'
      reviewed = pr.fetch('labels').any? { |label| label.casecmp(@order.fetch('reviewed_label')).zero? }
      if !intent[:force] && (completed.include?(number) || reviewed || @canceled_heads.include?([number, pr['head_sha']]))
        return result('skipped', [], 'Already reviewed. Use force for a new review.')
      end
      return result('preview', [summary(pr)]) if preview
      return result('started', [dispatch(pr, pending)])
    end
    begin
      pause_if_needed
    rescue PauseReviewOrder => e
      return result('skipped', [], e.message)
    end
    cap = [slots, @order.fetch('caps').fetch('max_reviews_per_sweep')].min
    changes = forge('list-prs').lazy.reject { |pr| completed.include?(pr['number']) || active.include?(pr['number']) || @canceled_heads.include?([pr['number'], pr['head_sha']]) }.
      select { |pr| matches?(pr) }.take(cap).map { |pr| summary(pr) }.to_a
    result('preview', changes)
  end

  def sweep
    completed, active, pending = reviews
    pause_if_needed
    caps = @order.fetch('caps')
    slots = [caps.fetch('max_parallel_reviews') - active.size, caps.fetch('max_reviews_per_sweep')].min
    return 'parallel limit reached' if slots <= 0
    started = 0
    forge('list-prs').each do |pr|
      number = pr.fetch('number')
      next if completed.include?(number) || active.include?(number) || @canceled_heads.include?([number, pr['head_sha']]) || !matches?(pr)
      review = dispatch(pr, pending)
      @started << {number: number, runId: review.fetch(:beadId)}
      puts "#{@name}: ##{number} -> #{review.fetch(:workflowId)}" unless quiet
      active.add(number)
      started += 1
      break if started >= slots
    end
    "started #{started}"
  end
end

# The sweep's outcome word as the JSON the control center and --json read.
def review_sweep_result(name, outcome, started)
  status, message = case outcome
                    when /\Astarted (\d+)\z/
                      count = Integer(Regexp.last_match(1))
                      ['started', count.zero? ? 'No eligible changes to review.' : "Started #{count} #{count == 1 ? 'review' : 'reviews'}."]
                    when 'disabled' then ['disabled', 'The automation is disabled.']
                    when 'already sweeping' then ['busy', 'Another sweep of this automation is running.']
                    when 'order changed during pause' then ['busy', 'The automation changed during the sweep.']
                    when 'parallel limit reached' then ['limited', 'The automation is at its parallel review limit.']
                    when /\Apaused: (.+)\z/ then ['paused', "The automation paused itself after #{Regexp.last_match(1)}."]
                    else raise SweepError, "unknown sweep outcome #{outcome}"
                    end
  {order: name, status: status, message: message, runs: started}
end

if $PROGRAM_NAME == __FILE__
  begin
    json = ARGV[4] == '1'
    sweeper = ReviewSweep.new(*ARGV.first(4))
    sweeper.quiet = json
    outcome = sweeper.run
    puts json ? JSON.generate(review_sweep_result(ARGV.fetch(2), outcome, sweeper.started)) : "#{ARGV.fetch(2)}: #{outcome}"
  rescue OrderRigError => e
    # A setting to fix, not a forge or Gas City failure.
    warn "review-sweep: #{e.message}"
    exit 2
  rescue SweepError, JSON::ParserError, ArgumentError, KeyError, SystemCallError => e
    warn "review-sweep: #{e.message}"
    exit 1
  end
end
