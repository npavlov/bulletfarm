# frozen_string_literal: true

require 'json'
require 'open3'
require 'fileutils'
require 'tempfile'
require 'uri'
require_relative '../order/manage'
require_relative '../../lib/sweep-log'

class QASweepError < StandardError; end
# The order names no rig bound in the city: the operator's setting to fix.
class QAOrderRigError < QASweepError; end

# Watches forge state, not delivery events. A transition exists only when this
# order previously recorded the same open change as a draft. State and native
# QA convoy metadata together make a crash-safe dispatch deduplication key.
class QASweep
  # QA runs this sweep started: {number:, runId:}. Quiet suppresses the per-run lines.
  attr_reader :started
  attr_accessor :quiet

  def initialize(city, directory, name, rigs)
    @city, @directory, @name = city, directory, name
    @rigs = rigs.lines.map { |line| line.chomp.split("\t", 2).first }
    @gc = ENV.fetch('GC_BIN', 'gc')
    @started = []
    @state_path = File.join(@city, '.gc', 'bulletfarm', 'qa-orders', "#{@name}.json")
  end

  def command(env, *args)
    output, error, status = Open3.capture3(env, *args)
    raise QASweepError, "#{File.basename(args.first)} #{File.basename(args[1])} exited #{status.exitstatus}: #{error.strip}" unless status.success?
    output
  end

  def beads(*args)
    command({}, @gc, '--city', @city, '--rig', @rig, 'bd', *args)
  end

  def forge(*args)
    JSON.parse(command({}, '/bin/bash', File.expand_path('../../lib/forge.sh', __dir__),
                       '--forge', @order.fetch('forge'), '--repo', @order.fetch('repository'),
                       '--host', @order.fetch('host'), *args))
  end

  def run
    File.open(@directory) do |dir|
      dir.flock(File::LOCK_SH)
      path = File.join(@directory, "#{@name}.toml")
      File.open(path) do |lock|
        unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          return 'already sweeping'
        end
        checker = File.expand_path('../../lib/qa-orders.sh', __dir__)
        @order = JSON.parse(command({}, '/bin/bash', checker, 'json', path))
        return 'disabled' unless @order.fetch('enabled')
        outcome = nil
        SweepLog.new(@city, @name, SweepLog.watch(@order)).record(@started) do
          outcome = sweep
          qa_sweep_result(@name, outcome, @started)
        end
        outcome
      end
    end
  end

  def sweep
    @rig = bound_rig
    @state = read_state
    started = 0
    failures = []
    forge('list-prs').each do |change|
      begin
        started += 1 if observe(change)
      rescue QASweepError, KeyError, JSON::ParserError, ArgumentError => e
        failures << e.message
      end
    end
    raise QASweepError, failures.join('; ') unless failures.empty?
    "started #{started}"
  end

  # The rig the order runs in, or QAOrderRigError naming the setting to fix.
  def bound_rig
    reason = OrderRig.problem(@order.fetch('rig'), @rigs)
    raise QAOrderRigError, "#{@name}: #{reason}" if reason
    OrderRig.resolve(@order.fetch('rig'), @rigs)
  end

  def read_state
    return {} unless File.file?(@state_path) && !File.symlink?(@state_path)
    parsed = JSON.parse(File.binread(@state_path))
    raise QASweepError, 'invalid QA observation state' unless parsed.is_a?(Hash) && parsed['version'] == 1 && parsed['changes'].is_a?(Hash)
    parsed.fetch('changes')
  rescue JSON::ParserError => e
    raise QASweepError, "cannot read QA observation state: #{e.message}"
  end

  def write_state
    FileUtils.mkdir_p(File.dirname(@state_path), mode: 0700)
    Tempfile.create('state', File.dirname(@state_path)) do |tmp|
      tmp.write(JSON.generate(version: 1, changes: @state))
      tmp.flush
      tmp.chmod(0600)
      File.rename(tmp.path, @state_path)
    end
  end

  # The change's number and the observation the sweep records for it, after
  # checking that the forge returned an open change with a head and a URL.
  def parse_change(change)
    number = Integer(change.fetch('number'))
    raise QASweepError, 'forge returned a non-open change' unless change.fetch('state') == 'open'
    head = change.fetch('head_sha').to_s
    raise QASweepError, 'forge returned no head revision' unless head.match?(/\A[a-f0-9]{40}([a-f0-9]{24})?\z/)
    url = change.fetch('url').to_s
    uri = URI.parse(url)
    raise QASweepError, 'forge returned an invalid change URL' unless %w[http https].include?(uri.scheme) && uri.host && uri.userinfo.nil?
    [number, {'draft'=>change.fetch('draft') == true, 'headSha'=>head, 'url'=>url}]
  rescue URI::InvalidURIError
    raise QASweepError, 'forge returned an invalid change URL'
  end

  # Only a change this order recorded as a draft that is now ready qualifies.
  def transition?(previous, current)
    previous && previous['draft'] == true && !current['draft']
  end

  def observe(change)
    number = Integer(change.fetch('number'))
    number, current = parse_change(change)
    head, url = current.values_at('headSha', 'url')
    key = number.to_s
    unless transition?(@state[key], current)
      @state[key] = current
      write_state
      return false
    end
    if dispatched?(number, head)
      @state[key] = current
      write_state
      return false
    end
    source = source_feature(number, head)
    env = {'BF_QA_AUTOMATION'=>@name, 'BF_QA_CHANGE_NUMBER'=>number.to_s, 'BF_QA_CHANGE_URL'=>url}
    result = JSON.parse(command(env, @gc, '--city', @city, '--rig', @rig, 'bulletfarm', 'qa', source, '--json'))
    raise QASweepError, 'Manual QA did not return a run' unless result['qaRunId'].to_s.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    @state[key] = current
    write_state
    @started << {number: number, runId: result.fetch('qaRunId')}
    puts "#{@name}: ##{number} -> #{result.fetch('qaRunId')}" unless quiet
    true
  rescue QASweepError, KeyError, JSON::ParserError, ArgumentError => e
    # Keep the old draft observation so a later sweep can retry a failed
    # dispatch. A crash after dispatch is recovered by dispatched? above.
    raise QASweepError, "QA ##{number}: #{e.message}"
  end

  def dispatched?(number, head)
    rows = JSON.parse(beads('list', '--all', '--type', 'convoy', '--limit', '0',
                            '--metadata-field', "bf.qa_order=#{@name}",
                            '--metadata-field', "bf.qa_change_number=#{number}",
                            '--metadata-field', "bf.qa_head=#{head}", '--json'))
    rows.any? { |row| row.dig('metadata', 'bf.qa_order') == @name && row.dig('metadata', 'bf.qa_change_number').to_i == number && row.dig('metadata', 'bf.qa_head') == head }
  end

  # Finished features published at this change and head, in this order's rig
  # and repository.
  def source_features(number, head)
    rows = JSON.parse(beads('list', '--all', '--type', 'convoy', '--limit', '0',
                            '--metadata-field', "bf.pr_number=#{number}",
                            '--metadata-field', "bf.published_head=#{head}",
                            '--metadata-field', "bf.rig=#{@rig}", '--json'))
    rows.select do |row|
      m = row.fetch('metadata', {})
      row['status'] == 'closed' && m['bf.phase'] == 'draft' && %w[full direct].include?(m['bf.flow']) &&
        m['bf.pr_number'].to_i == number && m['bf.published_head'] == head && m['bf.rig'] == @rig &&
        m['bf.forge'].to_s.casecmp(@order.fetch('forge')).zero? &&
        m['bf.forge_host'].to_s.casecmp(@order.fetch('host')).zero? &&
        m['bf.forge_repo'].to_s.casecmp(@order.fetch('repository')).zero?
    end
  end

  def source_feature(number, head)
    rows = source_features(number, head)
    unless rows.one?
      reason = rows.empty? ? 'no finished source feature matches this repository, change and pinned revision' : 'multiple finished source features match this change and revision'
      raise QASweepError, reason
    end
    rows.first.fetch('id')
  end

  # A dry run of the next sweep: for each open change, whether it would start
  # QA and, if not, why. It reads the forge, this order's recorded
  # observations and the rig's beads, and writes nothing: no observation, no
  # QA run, nothing on the forge. A disabled order is assessed as if enabled.
  # observed: false assesses with no recorded observations (unsaved settings
  # for another repository).
  def preview(path, observed: true)
    File.open(@directory) do |dir|
      dir.flock(File::LOCK_SH)
      @order = JSON.parse(command({}, '/bin/bash', File.expand_path('../../lib/qa-orders.sh', __dir__), 'json', path))
    end
    @rig = bound_rig
    @state = observed ? read_state : {}
    changes = forge('list-prs').map { |change| verdict(change) }
    {order: @name, enabled: @order.fetch('enabled'), forge: @order.fetch('forge'), host: @order.fetch('host'),
     repository: @order.fetch('repository'), rig: @rig, firstCheck: @state.empty?,
     message: preview_message(changes), changes: changes}
  end

  def verdict(change)
    item = {number: Integer(change.fetch('number')), title: change['title'].to_s, url: change['url'].to_s,
            headSha: change['head_sha'].to_s, draft: change['draft'] == true}
    begin
      number, current = parse_change(change)
    rescue QASweepError, KeyError, ArgumentError => e
      return item.merge(skip('invalid_change', "The forge returned this change incompletely: #{e.message}."))
    end
    previous = @state[number.to_s]
    unless transition?(previous, current)
      return item.merge(skip('draft', 'Still a draft: QA can start once it becomes ready for review.')) if current['draft']
      return item.merge(skip('not_seen_as_draft', 'Already ready for review when first seen: QA starts only for a draft this automation saw become ready.')) unless previous
      return item.merge(skip('no_transition', 'Already ready for review at the last check: no draft-to-ready transition.'))
    end
    head = current.fetch('headSha')
    return item.merge(skip('already_started', 'QA already started for this change at this revision.')) if dispatched?(number, head)
    rows = source_features(number, head)
    return item.merge(skip('no_source_feature', 'No finished feature was published at this change and revision.')) if rows.empty?
    return item.merge(skip('ambiguous_source_feature', 'More than one finished feature was published at this change and revision.')) unless rows.one?
    item.merge(decision: 'start', cause: 'ready_after_draft',
               detail: 'Became ready for review after this automation saw it as a draft.', sourceRunId: rows.first.fetch('id'))
  end

  def skip(cause, detail)
    {decision: 'skip', cause: cause, detail: detail}
  end

  def preview_message(changes)
    word = @order.fetch('forge') == 'gitlab' ? 'merge request' : 'pull request'
    open = "#{changes.size} open #{changes.size == 1 ? word : word + 's'}"
    count = changes.count { |item| item[:decision] == 'start' }
    text = if changes.empty? then "No open #{word}s."
           elsif count.zero? then "Would start no AI Manual QA run for the #{open}."
           else "Would start AI Manual QA for #{count} of the #{open}."
           end
    text += ' Its first check only records which are drafts.' if @state.empty? && !changes.empty?
    text += ' The automation is disabled: nothing starts until it is enabled.' unless @order.fetch('enabled')
    text
  end
end

# The sweep's outcome word as the JSON the control center and --json read.
def qa_sweep_result(name, outcome, started)
  status, message = case outcome
                    when /\Astarted (\d+)\z/
                      count = Integer(Regexp.last_match(1))
                      ['started', count.zero? ? 'No draft became ready for review since the last check.' : "Started #{count} AI Manual QA #{count == 1 ? 'run' : 'runs'}."]
                    when 'disabled' then ['disabled', 'The automation is disabled.']
                    when 'already sweeping' then ['busy', 'Another sweep of this automation is running.']
                    else raise QASweepError, "unknown sweep outcome #{outcome}"
                    end
  {order: name, status: status, message: message, runs: started}
end

if $PROGRAM_NAME == __FILE__
  begin
    json = ARGV[4] == '1'
    sweeper = QASweep.new(*ARGV.first(4))
    sweeper.quiet = json
    outcome = sweeper.run
    puts json ? JSON.generate(qa_sweep_result(ARGV.fetch(2), outcome, sweeper.started)) : "#{ARGV.fetch(2)}: #{outcome}"
  rescue QAOrderRigError => e
    # A setting to fix, not a forge or Gas City failure.
    warn "qa-sweep: #{e.message}"
    exit 2
  rescue QASweepError, JSON::ParserError, ArgumentError, KeyError, SystemCallError => e
    warn "qa-sweep: #{e.message}"
    exit 1
  end
end
