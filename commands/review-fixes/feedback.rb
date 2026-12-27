require 'tempfile'
require_relative '../rework/rework'

# What reviewers said about a run's published change: the comments on the forge,
# and the verified findings of its Code Reviews of that revision, which are
# there whether or not they were posted. The operator selects from both.
class ReviewFeedback < Rework
  def snapshot
    @item = record(@run)
    @meta = @item.fetch('metadata')
    raise 'expected a published pipeline convoy on this rig' unless @item['issue_type'] == 'convoy' &&
      field('rig') == @name && %w[full direct].include?(field('flow')) &&
      ((@item['status'] == 'closed' && field('phase') == 'draft') ||
       (@item['status'] != 'closed' && @meta['bf.rework_generation']))
    number = Integer(field('pr_number'))
    raise 'invalid published change number' unless number.positive?
    verify_change(number)
    reviews = finished_reviews(field('published_head'), number)
    findings = reviews.flat_map { |review| review_findings(review) }
    posted = findings.select { |finding| finding['posted'] && finding['key'] }.map { |finding| [finding['key'], finding['id']] }.to_h
    comments = forge('bf_forge_feedback', number.to_s).map do |item|
      key = item.fetch('body')[MARK, 1]
      body = item.fetch('body').sub(MARK, '').strip
      { 'id' => item.fetch('id'), 'author' => item.fetch('author'), 'body' => body,
        'path' => item['path'], 'line' => item['line'], 'resolved' => item['resolved'],
        'outdated' => item['outdated'], 'findingId' => posted[key], 'findings' => listed_findings(item.fetch('body'), number) }.reject { |_, value| value.nil? }
    end.reject { |item| item['body'].empty? }.sort_by { |item| item['id'] }
    raise 'ambiguous comment IDs from forge' unless comments.map { |c| c['id'] }.uniq.size == comments.size
    verify_change(number)
    result = {'runId' => @run, 'changeUrl' => field('pr_url'), 'headSha' => field('published_head'), 'comments' => comments,
              'findings' => findings.map { |finding| finding.reject { |name, value| name == 'key' || value.nil? } }}
    result.merge('snapshot' => Digest::SHA256.hexdigest(JSON.generate(result)))
  end

  MARK = /\s*<!-- bulletfarm-review key=([A-Za-z0-9._:-]+) -->\s*\z/.freeze
  SUMMARY = /<!-- bulletfarm-review key=summary-([0-9a-f]{40}|[0-9a-f]{64}) -->\s*\z/.freeze
  FINDING = %w[severity file line side claim impact evidence suggested_fix].freeze

  # A Code Review summary has one line for each finding without a comment of its
  # own. The record of the review that posted it has them in full; the forge
  # text only says which review that is. Nil for any other comment.
  def listed_findings(body, number)
    head = body[SUMMARY, 1] or return
    # A second review of a head finds the summary there and posts none.
    review = reviews_of(head, number).select { |row| row.dig('metadata', 'bf.posted').to_s == 'true' }.
      min_by { |row| row['created_at'].to_s }
    listed = review ? report_findings(review).select { |finding| finding['listed'] }.map { |finding| finding.slice(*FINDING) } : []
    listed unless listed.empty?
  end

  def reviews_of(head, number)
    (@reviews ||= {})[head] ||= JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--json', '--metadata-field', "bf.head_sha=#{head}",
                                                   '--metadata-field', "bf.change_number=#{number}")).
      select { |row| row.dig('metadata', 'bf.review_watch') && /\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z/.match?(row.fetch('id')) }
  end

  # The reviews of the revision that reached a verdict, the newest first.
  def finished_reviews(head, number)
    reviews_of(head, number).select { |row| %w[pass changes_requested].include?(row.dig('metadata', 'bf.verdict')) }.
      sort_by { |row| [row['created_at'].to_s, row['id']] }.reverse
  end

  # A review's own record has every verified finding in full.
  def report_findings(review)
    path = File.join(@city, '.gc/bulletfarm/reviews', @name, review.fetch('id'), 'report.json')
    return [] unless File.file?(path) && !File.symlink?(path)
    report = JSON.parse(File.read(path))
    report['head_sha'] == review.dig('metadata', 'bf.head_sha') ? Array(report['findings']) : []
  end

  # REVIEW:N names the review's Nth finding, in the order every surface lists them.
  def review_findings(review)
    posted = review.dig('metadata', 'bf.posted').to_s == 'true'
    report_findings(review).each_with_index.map do |finding, index|
      {'id' => "#{review.fetch('id')}:#{index + 1}", 'reviewId' => review.fetch('id'), 'posted' => posted && finding['state'] != 'resolved',
       'path' => finding['file'] || finding['path'], 'line' => finding['line'], 'side' => finding['side'], 'severity' => finding['severity'],
       'confidence' => finding['confidence'], 'claim' => finding['claim'], 'impact' => finding['impact'], 'evidence' => finding['evidence'],
       'suggestedFix' => finding['suggested_fix'], 'followUp' => finding['state'], 'key' => finding['key']}
    end
  end

  def verify_change(number)
    change = forge('bf_forge_get_pr', number.to_s)
    raise 'original change moved or closed; refresh the published run' unless change['state'] == 'open' &&
      change['number'] == number && change['url'] == field('pr_url') && change['source_branch'] == @branch &&
      change['target_branch'] == field('target') && change['head_sha'] == field('published_head')
  end

  NOTE_BYTES = 8192

  # The selected comments and findings go to rework in one file, whole. NOTE is
  # the operator's own, and OPTIONS say who works and which criteria it changes.
  def apply(ids, digest, findings: [], note: nil, **options)
    raise 'select one or more distinct comment or finding IDs' if (ids + findings).empty? || ids.uniq.size != ids.size || findings.uniq.size != findings.size
    raise "a note takes at most #{NOTE_BYTES} bytes" if note.to_s.bytesize > NOTE_BYTES
    data = snapshot
    raise 'review feedback changed; read it again before applying' unless data['snapshot'] == digest
    indexed = data.fetch('comments').map { |c| [c.fetch('id'), c] }.to_h
    selected = ids.sort.map { |id| indexed.fetch(id) { raise "unknown review comment #{id}" } }
    known = data.fetch('findings').map { |finding| [finding.fetch('id'), finding] }.to_h
    chosen = findings.sort.map do |id|
      known.fetch(id) { raise "#{id} is no finding of a Code Review of the published revision #{data.fetch('headSha')[0, 12]}" }
    end
    bytes = JSON.pretty_generate(data.merge('comments' => selected, 'findings' => chosen)) + "\n"
    dir = File.join(@city, '.gc/bulletfarm/receipts', @run)
    FileUtils.mkdir_p(dir, mode: 0700)
    file = File.join(dir, "feedback-#{Digest::SHA256.hexdigest(bytes)}.json")
    Tempfile.create(['.feedback-', '.json'], dir) do |tmp|
      tmp.write(bytes)
      tmp.flush
      File.rename(tmp.path, file)
    end
    what = [('comments' unless selected.empty?), ('Code Review findings' unless chosen.empty?)].compact.join(' and ')
    task = "Address the selected review #{what} for #{field('pr_url')} at #{data.fetch('headSha')}. " \
      "Read the selected #{what} in #{file}. Verify each request against the code, spec and rig rules before editing."
    task += ' Each finding is there in full: file and line, impact, evidence and suggested fix.' unless chosen.empty?
    task += ' The findings a Code Review summary lists on one line are there in full, under findings.' if selected.any? { |c| c['findings'] }
    own = note.to_s.strip
    task = "#{own}\n\n#{task}" unless own.empty?
    reopen(task, [], expected_head: data.fetch('headSha'), **options)
  end
end

begin
  city, name, rig, base, json = ARGV.shift(5)
  ids, findings, digest, note, options = [], [], nil, nil, {}
  OptionParser.new do |parser|
    parser.on('--snapshot DIGEST') { |value| digest = value }
    parser.on('--comment ID') { |value| ids << value }
    parser.on('--finding ID') { |value| findings << value }
    parser.on('--note NOTE') { |value| note = value }
    ReworkOptions.add(parser, options)
  end.parse!(ARGV)
  raise OptionParser::InvalidArgument, 'expected a run ID' unless ARGV.size == 1
  ReworkOptions.check(options)
  listing = ids.empty? && findings.empty? && !digest
  raise OptionParser::InvalidArgument, 'select with --snapshot and --comment or --finding what to send' if
    listing && (note || options[:light] || !options[:criteria].empty?)
  runner = ReviewFeedback.new(city, name, rig, base, ARGV.first)
  out = listing ? runner.snapshot : runner.apply(ids, digest, findings: findings, note: note, **options)
  if json == '1'
    puts JSON.generate(out)
  elsif out.key?('comments')
    puts "#{out['changeUrl']} at #{out['headSha']}", "Snapshot #{out['snapshot']}"
    out['comments'].each do |c|
      puts "#{c['id']}  #{c['author']}  #{[c['path'], c['line']].compact.join(':')}", c['body']
      puts "(rework gets the #{c['findings'].size} listed in full)" if c['findings']
      puts "(the same as finding #{c['findingId']})" if c['findingId']
    end
    out['findings'].each do |f|
      puts "Finding #{f['id']}  #{f['severity']}  #{[f['path'], f['line']].compact.join(':')}  #{f['posted'] ? 'posted' : 'only recorded'}", f['claim']
      puts "  Impact: #{f['impact']}" if f['impact']
      puts "  Evidence: #{f['evidence']}", "  Suggested fix: #{f['suggestedFix']}"
    end
    puts 'No comments or verified findings on this revision.' if out['comments'].empty? && out['findings'].empty?
  else
    puts "Run #{out.fetch('run_id')}: #{out.fetch('phase')}"
  end
rescue OptionParser::ParseError => e
  warn "review-fixes: #{e.message}"; exit 2
rescue StandardError => e
  warn "review-fixes: #{e.message}"; exit 1
end
