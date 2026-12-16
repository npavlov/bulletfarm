# What a run's verification says: which test or command verified each
# acceptance criterion, and the Verification section of the draft PR/MR that
# states it (docs/profile.md, "What the run verified").
#
#   ruby verification.rb check CITY RIG_NAME WORKTREE RECEIPT
#
# check validates the receipt's criterion mapping against its own commands
# and the confirmed profile's final checks: exit 0 when it holds or the
# receipt has none (written before the mapping existed), 1 when a criterion
# names a command that did not pass or does not exist, 75 when it cannot tell.
require 'json'
require 'open3'

module Verification
  # The section's own lines in the description. Everything outside them
  # belongs to people and is never changed.
  BEGIN_MARK = '<!-- bulletfarm-verification -->'.freeze
  END_MARK = '<!-- /bulletfarm-verification -->'.freeze
  HEADING = '## Verification'.freeze
  # Lines only the gate writes: they delimit a section that was written before
  # the markers existed (its introduction says so) or has lost a marker.
  INTRO = /\AThe final gate ran (?:these|no) commands on /.freeze
  UNMARKED_INTRO = /\AThe final gate ran these commands on \h+ before opening this draft:\z/.freeze
  UNMARKED_LINES = Regexp.union(UNMARKED_INTRO, /\A- (?:Passed|Failed|Skipped): `/,
                                /\ALeft to Manual QA: these final checks did not pass/, /\A- `final_checks\./).freeze
  OWN_LINES = Regexp.union(INTRO, UNMARKED_LINES, /\AAcceptance criteria:\z/,
                           /\A- (?:Verified|Left to Manual QA|Not recorded): /).freeze
  FINAL_CHECK = /\Afinal_checks\./
  ROLES = {'solo' => 'Solo', 'tester' => 'Tester', 'implementer' => 'Hand', 'backend' => 'Backend',
           'frontend' => 'Frontend', 'fullstack' => 'Fullstack', 'security' => 'Security'}.freeze

  module_function

  def one_line(text)
    text.to_s.strip.gsub(/\s*[\r\n]+\s*/, ' ')
  end

  # Two receipts mean the same criterion when only its spacing differs.
  def criterion_key(text)
    text.to_s.split.join(' ')
  end

  # --- the receipts' mapping -------------------------------------------------

  def references(receipt)
    receipt.fetch('acceptance', []).map { |a| [a['criterion'], a['commands'] || []] } +
      receipt.fetch('manual_qa', []).map { |m| [m['criterion'], m['final_checks'] || []] }
  end

  # Why a receipt's mapping cannot be used, or nil. The block returns the
  # names of the profile's final checks; it runs only when one is named.
  def mapping_problem(receipt)
    declared = nil
    references(receipt).each do |criterion, names|
      names.each do |name|
        ran = receipt.fetch('commands', []).select { |c| c['name'] == name }
        next if ran.any? && ran.all? { |c| c['exit_code'] == 0 }
        where = "acceptance criterion #{one_line(criterion).inspect} names #{name}"
        return "#{where}, which did not pass in this receipt's commands" if ran.any?
        return "#{where}, which is not in this receipt's commands; name the commands you ran, as listed there" unless FINAL_CHECK.match?(name)
        declared ||= yield
        return "#{where}, which the project profile does not declare" unless declared.include?(name)
      end
    end
    nil
  end

  # --- one result per criterion ----------------------------------------------

  # PLANNED is [{unit, criterion}] in design order, RECEIPTS is
  # [{role, unit, receipt}], COMMANDS the final gate's recorded commands.
  # A criterion is
  #   verified      every test or command a receipt names for it passed;
  #   manual_qa     a Tester reserved it, or what should verify it did not
  #                 pass, or nothing runnable covers it (reason says which);
  #   not_recorded  no receipt says what verified it.
  # The final gate's own result for a command decides; a command it did not
  # run counts as the receipt reports it.
  def criteria(planned, receipts, commands)
    entries = {}
    entry = lambda do |unit, text|
      entries[[unit, criterion_key(text)]] ||= {criterion: one_line(text), unit: unit, claims: [], reserved: [], uncovered: []}
    end
    planned.each { |p| entry.call(p[:unit], p[:criterion]) }
    receipts.each do |source|
      receipt = source[:receipt]
      claim = lambda do |item, name, tests|
        {role: source[:role], command: name, tests: tests, problem: command_problem(name, receipt, commands) ||
          (item['met'] == false || item['result'] == 'fail' ? "#{role_word(source[:role])} reported it as not met" : nil)}
      end
      receipt.fetch('acceptance', []).each do |item|
        found = entry.call(source[:unit], item.fetch('criterion'))
        next unless item['commands'].is_a?(Array)
        found[:uncovered] << "no test or command covers it; #{role_word(source[:role])} reported: #{one_line(item['evidence'])}" if item['commands'].empty?
        item['commands'].each { |name| found[:claims] << claim.call(item, name, item['test_ids'] || []) }
      end
      receipt.fetch('manual_qa', []).each do |item|
        found = entry.call(source[:unit], item.fetch('criterion'))
        checks = item['final_checks'] || []
        found[:reserved] << one_line(item['reason']) if checks.empty?
        checks.each { |name| found[:claims] << claim.call(item, name, []) }
      end
    end
    entries.values.map { |e| result(e) }
  end

  def result(entry)
    out = {criterion: entry[:criterion], unit: entry[:unit]}.compact
    problems = entry[:claims].map { |c| c[:problem] }.compact.uniq
    if entry[:reserved].any? || problems.any?
      out.merge(state: 'manual_qa', reason: (entry[:reserved] + problems).uniq.join('; '))
    elsif entry[:claims].any?
      out.merge(state: 'verified', verified_by: entry[:claims].map { |c| c.slice(:role, :command, :tests) }.uniq)
    elsif entry[:uncovered].any?
      out.merge(state: 'manual_qa', reason: entry[:uncovered].uniq.join('; '))
    else
      out.merge(state: 'not_recorded')
    end
  end

  def command_problem(name, receipt, commands)
    ran = commands.select { |c| c[:name] == name }
    if ran.any?
      bad = ran.find { |c| c[:result] != 'passed' } or return nil
      return "#{name} failed#{bad[:exit_code] ? " (exit #{bad[:exit_code]})" : ''}" if bad[:result] == 'failed'
      return "#{name} was skipped#{bad[:reason] ? ": #{bad[:reason]}" : ''}"
    end
    return "#{name} did not run" if FINAL_CHECK.match?(name)
    reported = receipt.fetch('commands', []).select { |c| c['name'] == name }
    return "no result is recorded for #{name}" if reported.empty?
    bad = reported.find { |c| c['exit_code'] != 0 }
    bad && "#{name} failed (exit #{bad['exit_code']})"
  end

  def role_word(role)
    ROLES.fetch(role, role.to_s)
  end

  # --- the section in the description ----------------------------------------

  def code(text)
    text = one_line(text)
    text.include?('`') ? "`` #{text} ``" : "`#{text}`"
  end

  # Criteria and reasons are plain Markdown from a receipt; an unclosed
  # comment in one would hide the rest of the description.
  def prose(text)
    one_line(text).gsub('<!--', '&lt;!--')
  end

  # RECORD is bf.verification as parsed JSON.
  def section(record)
    head = record.fetch('head')[0, 12]
    commands = record.fetch('commands')
    note = 'Bullet Farm rewrites this section on every publish; write notes outside it.'
    lines = [BEGIN_MARK, HEADING, '']
    lines << (commands.empty? ? "The final gate ran no commands on #{head}: the project profile declares none. #{note}" :
      "The final gate ran these commands on #{head} before publishing it. #{note}")
    lines << '' unless commands.empty?
    commands.each { |c| lines << command_line(c) }
    criteria = record['criteria'] || []
    lines += ['', 'Acceptance criteria:', ''] + criteria.map { |c| criterion_line(c) } unless criteria.empty?
    left = commands.select { |c| c['final'] && c['result'] != 'passed' }
    unless left.empty?
      lines += ['', 'Left to Manual QA: these final checks did not pass on this revision.', '']
      left.each { |c| lines << "- #{code(c['name'])}#{c['verifies'] ? " — #{prose(c['verifies'])}" : ''}" }
    end
    (lines + ['', END_MARK]).join("\n") + "\n"
  end

  def command_line(c)
    what = c['verifies'] ? "#{prose(c['verifies'])} (#{code(c['command'])})" : code(c['command'])
    note = []
    note << 'advisory' if c['advisory']
    note << "exit #{c['exit_code']}" if c['result'] == 'failed'
    note << prose(c['reason']) if c['reason']
    "- #{c['result'].capitalize}: #{code(c['name'])} — #{what}#{note.empty? ? '' : " (#{note.join('; ')})"}"
  end

  def criterion_line(c)
    unit = c['unit'] ? " (unit #{code(c['unit'])})" : ''
    text = "#{prose(c['criterion'])}#{unit}"
    case c['state']
    when 'verified'
      by = c.fetch('verified_by').map do |v|
        tests = v['tests'] || []
        named = tests.first(5).map { |t| code(t) }.join(', ') + (tests.size > 5 ? " and #{tests.size - 5} more" : '')
        "#{code(v['command'])}#{tests.empty? ? '' : ": #{named}"} (#{role_word(v['role'])})"
      end
      "- Verified: #{text} — by #{by.join('; ')}"
    when 'manual_qa' then "- Left to Manual QA: #{text} — #{prose(c['reason'])}"
    else "- Not recorded: #{text}"
    end
  end

  # BODY with its Verification section replaced by SECTION, or SECTION at its
  # end when it has none. Every byte outside the section is kept; from the
  # first heading a person added inside it, the text moves below it.
  def splice(body, section)
    lines = body.lines
    fenced = fenced_lines(lines)
    range = section_range(lines, fenced)
    if range.nil?
      eol = body.include?("\r\n") ? "\r\n" : "\n"
      gap = body.empty? ? '' : body.end_with?("\n") ? eol : eol * 2
      return body + gap + section.gsub("\n", eol)
    end
    eol = lines[range.begin].end_with?("\r\n") ? "\r\n" : "\n"
    own = section.gsub("\n", eol)
    headings = range.select { |i| !fenced[i] && lines[i].match?(/\A {0,3}\#{1,6}(?:\s|\z)/) }
    headings.shift if headings.any? && lines[headings.first].strip == HEADING
    kept = headings.first
    if kept
      inside = lines[kept..range.end]
      inside.pop if inside.last.strip == END_MARK
      own += eol + inside.join
    elsif !lines[range.end].end_with?("\n")
      own = own.chomp
    end
    lines[0...range.begin].join + own + lines[(range.end + 1)..-1].join
  end

  # The lines inside (or delimiting) a fenced code block, where neither a
  # heading nor a marker means anything. A fence never closed hides nothing.
  def fenced_lines(lines)
    open = nil
    opened = 0
    fenced = lines.each_with_index.map do |line, i|
      fence = line[/\A {0,3}(`{3,}|~{3,})/, 1]
      if open
        open = nil if fence && fence.start_with?(open) && line.strip == fence
        true
      else
        open = fence
        opened = i if fence
        !fence.nil?
      end
    end
    open ? fenced.each_index.map { |i| i < opened && fenced[i] } : fenced
  end

  def section_range(lines, fenced)
    at = ->(mark) { lines.each_index.select { |i| !fenced[i] && lines[i].strip == mark } }
    begins = at.call(BEGIN_MARK)
    at.call(END_MARK).each do |last|
      first = begins.select { |i| i < last }.last
      return (first..last) if first
    end
    start = begins.first || at.call(HEADING).find do |i|
      following = lines[(i + 1)..-1].find { |l| !l.strip.empty? }
      following && INTRO.match?(following)
    end
    return nil unless start
    intro = lines[(start + 1)..-1].map(&:strip).find { |l| INTRO.match?(l) }
    own = UNMARKED_INTRO.match?(intro.to_s) ? UNMARKED_LINES : OWN_LINES
    last = start
    ((start + 1)...lines.size).each do |i|
      text = lines[i].strip
      next if text.empty?
      break unless !fenced[i] && (own.match?(text) || [END_MARK, HEADING].include?(text))
      last = i
    end
    (start..last)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    mode, city, name, tree, file = ARGV
    raise ArgumentError, 'expected check CITY RIG_NAME WORKTREE RECEIPT' unless mode == 'check' && file
    problem = Verification.mapping_problem(JSON.parse(File.read(file))) do
      profile, status = Open3.capture2('/bin/bash', File.join(__dir__, 'profile.sh'), 'confirmed', city, name, tree)
      raise IOError, 'the confirmed project profile is unavailable' unless status.success?
      JSON.parse(profile).fetch('final_checks', {}).keys.map { |key| "final_checks.#{key}" }
    end
    if problem
      warn "receipt: #{problem}"
      exit 1
    end
  rescue ArgumentError, IOError, SystemCallError, KeyError, JSON::ParserError => e
    warn "receipt mapping: #{e.message}"
    exit 75
  end
end
