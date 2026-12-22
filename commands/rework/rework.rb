require 'optparse'
require_relative '../../lib/design-flow'
require_relative '../../lib/change-checks'
require_relative '../../lib/run-round'
require_relative '../../lib/run-publication'

class Rework < DesignFlow
  include ChangeChecks
  include RunPublication

  def prepare_tree(sha)
    command('/bin/bash', '-c', '
      . "$1/worktree.sh"; tree="$(_bf_worktree_path "$2" "$3" "$4/run")" || exit 1
      branch="bulletfarm/run-$4"
      git -C "$2" fetch --no-tags --no-write-fetch-head origin "+refs/heads/$branch:refs/remotes/origin/$branch" || exit 1
      [ "$(git -C "$2" rev-parse "refs/remotes/origin/$branch")" = "$5" ] || { bf_err "published branch moved since this run"; exit 1; }
      if ! _bf_worktree_owned "$2" "$tree" "$branch"; then
        if git -C "$2" show-ref --quiet --verify "refs/heads/$branch"; then
          [ "$(git -C "$2" rev-parse "refs/heads/$branch")" = "$5" ] || { bf_err "local branch $branch is not at its published commit"; exit 1; }
        fi
        _bf_worktree_restore "$2" "$tree" "$branch" "$5" >/dev/null || exit 1
      fi
      [ "$(git -C "$tree" rev-parse HEAD)" = "$5" ] && [ -z "$(git -C "$tree" status --porcelain --untracked-files=all)" ] ||
        { bf_err "run checkout must be clean and at its published commit"; exit 1; }
      printf "%s" "$tree"
    ', 'rework-worktree', File.join(__dir__, '../../lib'), @rig, @base, @run, sha).strip
  end

  def reopen(note, units, expected_head: nil)
    raise 'supply a nonblank rework note of at most 16 KiB' unless note.is_a?(String) && /\S/.match?(note) && note.bytesize <= 16_384
    raise 'expected distinct valid unit IDs' unless units.uniq.size == units.size && units.all? { |u| /\A[a-z0-9][a-z0-9-]*\z/.match?(u) }
    lock_dir = File.join(@city, '.gc/bulletfarm/run-locks', @name)
    FileUtils.mkdir_p(lock_dir, mode: 0700)
    File.open(File.join(lock_dir, @run), 'a', 0600) do |lock|
      lock.flock(File::LOCK_EX)
      @item = record(@run)
      @meta = @item.fetch('metadata')
      raise 'expected a pipeline convoy on this rig' unless @item['issue_type']=='convoy' && @meta['bf.rig']==@name && %w[full direct].include?(field('flow'))
      settle_publication
      raise 'published revision changed; read it again' if expected_head && expected_head != field('published_head')
      same = @meta['bf.rework_note'] == note && @meta['bf.rework_units'].to_s == JSON.generate(units)
      if @item['status'] != 'closed'
        raise 'this run already has work in progress' unless same
        return resume_work
      end
      raise 'rework requires a finished feature with a published change' unless field('phase') == 'draft' &&
        @meta['bf.pr_number'].to_i.positive? && @meta['bf.pr_url'].to_s.match?(/\Ahttps?:\/\//)
      sha = field('published_head')
      raise 'invalid published revision' unless /\A[a-f0-9]{40}([a-f0-9]{24})?\z/.match?(sha)
      raise 'direct runs have no design units' if field('flow') == 'direct' && !units.empty?
      @tree = prepare_tree(sha)
      @spec = File.realpath(File.expand_path(field('spec_dir'), @tree))
      raise 'spec escapes assigned worktree' unless @spec.start_with?(@tree+'/')
      @design = File.join(@spec, 'design.md')
      if !units.empty?
        accepted = inspect_design
        raise 'accepted design differs from the published worktree' unless accepted.fetch('sha256') == field('design_sha256')
        missing = units - accepted.fetch('plan').fetch('units').map { |u| u.fetch('id') }
        raise "unknown design unit: #{missing.join(', ')}" unless missing.empty?
      end
      epoch = RunRound.next_rework(@meta)
      attrs = {'bf.rework_generation'=>epoch, 'bf.rework_base'=>sha,'bf.rework_note'=>note,'bf.rework_units'=>JSON.generate(units),
        'bf.replan_note'=>note, 'bf.implementation_base'=>sha, 'bf.phase'=>'rework_queuing',
        'bf.plan_generation'=>field('flow') == 'full' && units.empty? ? RunRound.next_plan(@meta) : field('plan_generation').to_i}
      # Keep each note, selected units and starting revision on its own durable
      # record. This also makes a retry after partial setup recoverable.
      audit = "#{@run}-rework-#{epoch}"
      old = JSON.parse(command(*@bd,'list','--all','--id',audit,'--json'))
      previous = %w[unit_convoy crew_start crew_workflows build_workflow solo_head solo_receipt tester_receipt plan_workflow plan_assignment review_workflow review_assignment review_design_sha256 design_reviewed_sha256 design_review_verdict design_review_reason design_review_summary design_review_receipt approval_id blocked_unit verified_head publish_title publish_body]
      evidence = attrs.merge('bf.kind'=>'rework_request','bf.run_id'=>@run).merge(RunRound.evidence(@meta))
      previous.each { |key| evidence["bf.previous_#{key}"] = @meta["bf.#{key}"] if @meta.key?("bf.#{key}") }
      if old.empty?
        command(*@bd,'create',"Rework #{@run}, round #{epoch}",'--id',audit,'--status','closed','--silent',
                '--metadata',JSON.generate(evidence))
      elsif old.first.fetch('metadata')['bf.kind'] != 'rework_request' || old.first.fetch('metadata')['bf.rework_base'] != sha
        raise 'existing rework record belongs to another request'
      elsif old.first.fetch('metadata')['bf.rework_note'] != note || old.first.fetch('metadata')['bf.rework_units'] != JSON.generate(units)
        raise 'resume the existing rework request with its recorded note and units'
      end
      obsolete = (previous.map { |key| "bf.#{key}" } << RunRound::NOTE).select { |key| @meta.key?(key) }
      obsolete.each { |key| attrs[key] = nil }
      command(*@bd, 'update', @run, '--status','open','--metadata',JSON.generate(attrs))
      @meta.merge!(attrs)
      resume_work
    end
  end

  # Rework with the checks that fail on the published revision added to the
  # operator's note. The head they were read for is the one reopened.
  def reopen_with_failing_checks(note, units)
    raise 'supply a nonblank rework note of at most 16 KiB' unless note.is_a?(String) && /\S/.match?(note)
    full = note_with_failing_checks(note)
    reopen(full, units, expected_head: field('published_head'))
  end

  def resume_work
    if @tree.nil?
      @tree = File.join(File.realpath(@base), @run, 'run')
      @spec = File.realpath(File.expand_path(field('spec_dir'), @tree))
      @design = File.join(@spec, 'design.md')
    end
    return release_crew if field('phase') == 'implementing' && @meta['bf.crew_start']
    selected = JSON.parse(field('rework_units'))
    return state unless field('phase') == 'rework_queuing' || (field('phase') == 'approved' && !selected.empty?)
    if field('flow') == 'direct'
      queue_direct
    elsif selected.empty?
      queue_architect
    else
      update('phase'=>'approved')
      start_units
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, name, rig, base, json = ARGV.shift(5)
    units, note, checks = [], nil, false
    OptionParser.new do |p|
      p.on('--note NOTE') { |v| note = v }
      p.on('--unit UNIT') { |v| units << v }
      p.on('--failing-checks') { checks = true }
    end.parse!(ARGV)
    raise OptionParser::InvalidArgument, 'expected a source run' unless ARGV.size == 1
    rework = Rework.new(city,name,rig,base,ARGV.first)
    out = checks ? rework.reopen_with_failing_checks(note, units.sort) : rework.reopen(note, units.sort)
    puts(json == '1' ? JSON.generate(out) : "Run #{out.fetch('run_id')}: #{out.fetch('phase')}")
  rescue OptionParser::ParseError => e
    warn "rework: #{e.message}"; exit 2
  rescue StandardError => e
    warn "rework: #{e.message}"; exit 1
  end
end
