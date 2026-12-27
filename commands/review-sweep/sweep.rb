# frozen_string_literal: true

require 'json'
require 'open3'
require 'set'
require 'fileutils'
require 'shellwords'
require 'tempfile'
require_relative '../order/manage'
require_relative '../../lib/sweep-log'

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
    output, error, status = Open3.capture3(*args)
    # A failure's reason belongs in the message: the order's last check shows it.
    raise SweepError, "#{File.basename(args.first)} #{File.basename(args[1])} exited #{status.exitstatus}: #{error.strip}" unless status.success?
    $stderr.write(error)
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
        @watch = SweepLog.watch(@order)
        return recorded_sweep unless intent
        bind_rig
        manual_review(intent)
      end
    end
  rescue PauseReviewOrder => e
    pause(e.message)
  end

  # The order's last check is its last sweep: a manual review of one change
  # and a preview are not recorded.
  def recorded_sweep
    outcome = paused = nil
    @log = SweepLog.new(@city, @name, @watch)
    @log.record(@started) do
      begin
        bind_rig
        outcome = sweep
      rescue PauseReviewOrder => e
        paused = e
        outcome = "paused: #{e.message}"
      end
      review_sweep_result(@name, outcome, @started)
    end
    raise paused if paused
    outcome
  end

  # Upgrade to the writer's lock after releasing both read locks. An edit
  # that won this race supersedes the old snapshot and must be preserved.
  def pause(reason)
    return "paused: #{reason}" if ReviewOrders.new(@directory).change('disable', @name, [], expected: @revision, pause_reason: reason)
    outcome = 'order changed during pause'
    @log&.finish(*review_sweep_result(@name, outcome, @started).values_at(:status, :message))
    outcome
  rescue StandardError, SystemExit => e
    @log&.finish('failed', "could not pause after #{reason}: #{e.message}")
    raise
  end

  def bind_rig
    reason = OrderRig.problem(@order.fetch('rig'), @rigs)
    raise OrderRigError, "#{@name}: #{reason}" if reason
    @rig = OrderRig.resolve(@order.fetch('rig'), @rigs)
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
    @history = []
    rows.each_with_index do |row, index|
      id = row.fetch('id')
      meta = row.fetch('metadata')
      number = Integer(meta.fetch('bf.change_number'))
      run = {id: id, number: number, head: meta['bf.head_sha'].to_s, handoff: meta['bf.handoff_digest'].to_s, active: false, index: index}
      if row.fetch('status') == 'closed'
        outcome = meta['bf.review_outcome']
        record_outcome(row['id'], outcome, meta['bf.review_finished_at'] || row['closed_at'])
        completed.add(number) if outcome == 'pass'
        @canceled_heads << [number, meta['bf.head_sha']] if %w[cancel canceled].include?(outcome)
        @history << run.merge(outcome: outcome, finished: meta['bf.review_finished_at'] || row['closed_at'])
        next
      end
      # gc stamps every formula input onto its root when inserting it. This
      # also finds a workflow if the cook was interrupted before its reply.
      root = review_root(id)
      if root.nil?
        pending[number] = id
      elsif root.fetch('status') != 'closed'
        active.add(number)
        @history << run.merge(active: true)
      else
        outcome = root.fetch('metadata').fetch('gc.outcome', 'fail')
        finished = root['closed_at']
        if reconcile
          finished = finish_attempt(id, outcome, finished, root.fetch('id'))
        else
          record_outcome(id, outcome, finished)
        end
        completed.add(number) if outcome == 'pass'
        @history << run.merge(outcome: outcome, finished: finished)
      end
    end
    [completed, active, pending]
  end

  CANCELED = %w[cancel canceled].freeze

  # The review run a manual request would duplicate: an active one, else a
  # finished or canceled one of the same head, else a finished one of an
  # earlier head. The most recent of each kind wins.
  def existing_review(number, head)
    runs = @history.select { |run| run[:number] == number }.
      sort_by { |run| [run[:finished].to_s, run[:index]] }.reverse
    runs.find { |run| run[:active] } ||
      runs.find { |run| run[:head] == head && (run[:outcome] == 'pass' || CANCELED.include?(run[:outcome])) } ||
      runs.find { |run| run[:outcome] == 'pass' }
  end

  # The finished review a new one of HEAD can build on: the latest, when it
  # reviewed another revision and its verified findings are on record. Another
  # review of the same revision looks at the whole change again.
  def earlier_review(number, head)
    run = @history.select { |row| row[:number] == number && row[:outcome] == 'pass' }.
      max_by { |row| [row[:finished].to_s, row[:index]] }
    run unless run.nil? || run[:head] == head || run[:handoff].empty?
  end

  def revision(sha)
    sha.to_s.empty? ? 'an unrecorded head' : "head #{sha[0, 12]}"
  end

  # A skipped request that names the run it would duplicate, so the operator
  # can open it, and says whether force would start another one.
  def refuse_existing(run, pr)
    number, head = pr.fetch('number'), pr.fetch('head_sha')
    same = run[:head] == head
    reason = if run[:active]
               "Change ##{number} is already being reviewed: run #{run[:id]} is active at " \
                 "#{same ? 'the same head' : revision(run[:head])}. Wait for it to finish, or abort it before starting another."
             elsif CANCELED.include?(run[:outcome])
               "The review of change ##{number} at #{revision(head)} was canceled: run #{run[:id]}. " \
                 'Use force to review this revision again.'
             elsif same
               "Change ##{number} at #{revision(head)} was already reviewed: run #{run[:id]} finished" \
                 "#{run[:finished] ? ' at ' + run[:finished] : ''}. Use force for another review of the same head."
             else
               "Change ##{number} was already reviewed at an earlier head (#{revision(run[:head])}): run #{run[:id]}. " \
                 "Use force to review what changed since at #{revision(head)}; add full to review the whole change again."
             end
    existing = {runId: run[:id], active: run[:active], headSha: run[:head], sameHead: same}
    existing[:outcome] = run[:outcome] if run[:outcome]
    existing[:finishedAt] = run[:finished] if run[:finished]
    result('skipped', [], reason).merge(existing: existing)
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
    finished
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
  # city, and precise rig store in a local, atomically installed executable,
  # which finds programs as every other gate does (lib/gate-env.sh).
  # Ruby comes from PATH, as in every other gate: the running one's own path
  # names its version, and an upgrade removes it under a review in flight.
  def gate_script
    dir = File.join(@city, '.gc', 'bulletfarm', 'review-gates')
    FileUtils.mkdir_p(dir, mode: 0700)
    target = File.join(dir, @rig + '.sh')
    check = command('/bin/bash', '-c', '. "$1"; bf_installed_path "$2"', 'installed-path',
                    File.join(LIB, 'common.sh'), File.join(__dir__, 'check.rb')).strip
    setup = command('/bin/bash', '-c', '. "$1"; bf_gate_env "$2"', 'gate-env', File.join(LIB, 'cc-binary.sh'), @city)
    Tempfile.create('gate', dir) do |tmp|
      args = ['ruby', '--disable-gems', check, @city, @rig]
      tmp.write("#!/bin/bash\n#{setup}exec #{args.shelljoin}\n")
      tmp.flush
      tmp.chmod(0700)
      File.rename(tmp.path, target)
    end
    target
  end

  def dispatch(pr, pending, full: false)
    number = pr.fetch('number')
    id = pending[number]
    if id
      beads('update', id, '--set-metadata', 'bf.review_full=true') if full
    else
      metadata = { 'bf.review_watch' => @watch, 'bf.order_name' => @name, 'bf.change_number' => number,
                   'bf.head_sha' => pr.fetch('head_sha'), 'bf.max_inline_comments' => @order.fetch('caps').fetch('max_inline_comments') }
      %w[forge host repository mode reviewed_label].each { |key| metadata["bf.#{key}"] = @order.fetch(key) }
      metadata['bf.review_full'] = 'true' if full
      # A full review needs the earlier one too: its findings have threads.
      if (earlier = earlier_review(number, pr.fetch('head_sha')))
        metadata.merge!('bf.previous_review' => earlier[:id], 'bf.previous_head' => earlier[:head],
                        'bf.previous_handoff' => earlier[:handoff])
      end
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
    # The review bead is the run every surface opens; the root is gc's workflow.
    summary(pr).merge(runId: id, workflowId: out.fetch('root_id'), beadId: id)
  end

  def summary(pr)
    {number: pr.fetch('number'), title: pr.fetch('title'), url: pr.fetch('url'), headSha: pr.fetch('head_sha')}
  end

  def result(status, changes, reason = nil)
    output = {order: @name, status: status, changes: changes}
    # Whether the review writes its findings on the change, or only records them.
    output[:postsFindings] = @order.fetch('mode') == 'post' if @order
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
    if number
      pr = forge('get-pr', number.to_s)
      # An active review is never duplicated, even with force: abort it first.
      return refuse_existing(existing_review(number, pr.fetch('head_sha')), pr) if active.include?(number)
      return result('skipped', [], 'The order has reached its parallel review limit.') if slots <= 0
      return result('skipped', [], 'The change is closed.') unless pr.fetch('state') == 'open'
      unless intent[:force]
        run = existing_review(number, pr.fetch('head_sha'))
        return refuse_existing(run, pr) if run
        label = @order.fetch('reviewed_label')
        if pr.fetch('labels').any? { |name| name.casecmp(label).zero? }
          return result('skipped', [], "Change ##{number} carries the #{label} label, so it counts as reviewed. Use force for a new review.")
        end
      end
      return result('preview', [summary(pr)]) if preview
      return result('started', [dispatch(pr, pending, full: intent[:full])])
    end
    return result('skipped', [], 'The order has reached its parallel review limit.') if slots <= 0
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
      puts "#{@name}: ##{number} -> #{review.fetch(:runId)}" unless quiet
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
