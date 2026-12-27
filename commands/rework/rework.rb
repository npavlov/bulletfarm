require 'optparse'
require_relative '../../lib/design-flow'
require_relative '../../lib/change-checks'
require_relative '../../lib/run-round'
require_relative '../../lib/run-publication'
require_relative '../../lib/criteria'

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

  # LIGHT: one agent (Solo) does the work on the run branch, with no Architect,
  # design review or units. A direct run works that way in every round.
  # CRITERIA: [original, changed] pairs, the acceptance criteria NOTE changes.
  def reopen(note, units, expected_head: nil, light: false, criteria: [])
    raise 'choose either one agent on the run branch or design units' if light && !units.empty?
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
      light &&= field('flow') == 'full'
      same = same_request?(@meta, @meta['bf.rework_generation'], note, units, light, criteria)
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
      raise 'accepted design differs from the published worktree' if light && accepted_digest != field('design_sha256')
      criteria = Criteria.check(criteria, recorded_criteria, units)
      check_criteria_file unless criteria.empty?
      epoch = RunRound.next_rework(@meta)
      attrs = {'bf.rework_generation'=>epoch, 'bf.rework_base'=>sha,'bf.rework_note'=>note,'bf.rework_units'=>JSON.generate(units),
        'bf.replan_note'=>note, 'bf.implementation_base'=>sha, 'bf.phase'=>'rework_queuing',
        'bf.plan_generation'=>field('flow') == 'full' && units.empty? && !light ? RunRound.next_plan(@meta) : field('plan_generation').to_i}
      attrs['bf.rework_light'] = 'true' if light
      unless criteria.empty?
        at = Time.now.utc.iso8601
        attrs[Criteria::KEY] = JSON.generate(Criteria.changes(@meta) +
          criteria.map { |original, changed| {'original' => original, 'changed' => changed, 'round' => epoch, 'at' => at} })
      end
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
      elsif !same_request?(old.first.fetch('metadata'), epoch, note, units, light, criteria)
        raise 'resume the existing rework request with its recorded note, units, agent and criteria'
      end
      # Solo's receipt of a light rework still speaks for the units this round
      # leaves alone.
      previous -= ['solo_receipt'] if field('flow') == 'full' && !units.empty?
      obsolete = (previous.map { |key| "bf.#{key}" } << RunRound::NOTE << 'bf.criteria_commit').select { |key| @meta.key?(key) }
      obsolete << 'bf.rework_light' if @meta.key?('bf.rework_light') && !light
      obsolete.each { |key| attrs[key] = nil }
      command(*@bd, 'update', @run, '--status','open','--metadata',JSON.generate(attrs))
      @meta.merge!(attrs)
      resume_work
    end
  end

  # Whether META records this very request, so that repeating it goes on with it.
  def same_request?(meta, round, note, units, light, criteria)
    asked = criteria.map { |pair| pair.map { |text| Criteria.key(text) } }
    meta['bf.rework_note'] == note && meta['bf.rework_units'].to_s == JSON.generate(units) &&
      (meta['bf.rework_light'].to_s == 'true') == light &&
      Criteria.pairs(meta, round).map { |pair| pair.map { |text| Criteria.key(text) } } == asked
  end

  # The criteria the final gate recorded for the published revision.
  def recorded_criteria
    JSON.parse(@meta['bf.verification'].to_s.empty? ? '{}' : @meta['bf.verification'])['criteria'] || []
  end

  def accepted_digest
    File.file?(@design) && !File.symlink?(@design) && Digest::SHA256.file(@design).hexdigest
  end

  def check_criteria_file
    path = File.join(@spec, Criteria::FILE)
    raise "the spec folder has its own #{Criteria::FILE}; rename it on the run branch first" if
      File.symlink?(path) || File.exist?(path) && !(File.file?(path) && File.read(path, encoding: 'UTF-8').start_with?(Criteria::TITLE))
  end

  # criteria-changes.md reaches the run branch before any agent starts.
  def commit_criteria
    changes = Criteria.changes(@meta)
    return if Criteria.pairs(@meta, field('rework_generation')).empty? || !@meta['bf.criteria_commit'].to_s.empty?
    check_criteria_file
    path = File.join(@spec, Criteria::FILE)
    bytes = Criteria.render(changes)
    File.binwrite(path, bytes)
    update('criteria_commit' => commit_file(path, bytes, "Record changed acceptance criteria for #{@run}"))
  end

  # Rework with the checks that fail on the published revision added to the
  # operator's note. The head they were read for is the one reopened.
  def reopen_with_failing_checks(note, units, **options)
    raise 'supply a nonblank rework note of at most 16 KiB' unless note.is_a?(String) && /\S/.match?(note)
    full = note_with_failing_checks(note)
    reopen(full, units, expected_head: field('published_head'), **options)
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
    commit_criteria
    if solo_works?
      queue_direct
    elsif selected.empty?
      queue_architect
    else
      update('phase'=>'approved')
      start_units
    end
  end
end

# The options a rework takes from every verb that starts one.
module ReworkOptions
  def self.add(parser, options)
    options.merge!(light: false, criteria: [])
    parser.on('--light') { options[:light] = true }
    parser.on('--criterion TEXT') do |text|
      raise OptionParser::InvalidArgument, 'every --criterion needs its --becomes' if options[:criteria].any? { |pair| pair.size == 1 }
      options[:criteria] << [text]
    end
    parser.on('--becomes TEXT') do |text|
      raise OptionParser::InvalidArgument, '--becomes follows the --criterion it changes' unless options[:criteria].last&.size == 1
      options[:criteria].last << text
    end
  end

  def self.check(options)
    raise OptionParser::InvalidArgument, 'every --criterion needs its --becomes' if options[:criteria].any? { |pair| pair.size == 1 }
    options
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, name, rig, base, json = ARGV.shift(5)
    units, note, checks, options = [], nil, false, {}
    OptionParser.new do |p|
      p.on('--note NOTE') { |v| note = v }
      p.on('--unit UNIT') { |v| units << v }
      p.on('--failing-checks') { checks = true }
      ReworkOptions.add(p, options)
    end.parse!(ARGV)
    raise OptionParser::InvalidArgument, 'expected a source run' unless ARGV.size == 1
    raise OptionParser::InvalidArgument, 'choose either --light or --unit' if options[:light] && !units.empty?
    ReworkOptions.check(options)
    rework = Rework.new(city,name,rig,base,ARGV.first)
    out = checks ? rework.reopen_with_failing_checks(note, units.sort, **options) : rework.reopen(note, units.sort, **options)
    puts(json == '1' ? JSON.generate(out) : "Run #{out.fetch('run_id')}: #{out.fetch('phase')}")
  rescue OptionParser::ParseError => e
    warn "rework: #{e.message}"; exit 2
  rescue StandardError => e
    warn "rework: #{e.message}"; exit 1
  end
end
