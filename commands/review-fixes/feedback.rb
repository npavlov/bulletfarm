require 'tempfile'
require_relative '../rework/rework'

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
    comments = forge('bf_forge_feedback', number.to_s).map do |item|
      body = item.fetch('body').sub(/\s*<!-- bulletfarm-review key=[A-Za-z0-9._:-]+ -->\s*\z/, '').strip
      { 'id' => item.fetch('id'), 'author' => item.fetch('author'), 'body' => body,
        'path' => item['path'], 'line' => item['line'], 'resolved' => item['resolved'],
        'outdated' => item['outdated'], 'findings' => listed_findings(item.fetch('body'), number) }.reject { |_, value| value.nil? }
    end.reject { |item| item['body'].empty? }.sort_by { |item| item['id'] }
    raise 'ambiguous comment IDs from forge' unless comments.map { |c| c['id'] }.uniq.size == comments.size
    verify_change(number)
    result = {'runId' => @run, 'changeUrl' => field('pr_url'), 'headSha' => field('published_head'), 'comments' => comments}
    result.merge('snapshot' => Digest::SHA256.hexdigest(JSON.generate(result)))
  end

  SUMMARY = /<!-- bulletfarm-review key=summary-([0-9a-f]{40}|[0-9a-f]{64}) -->\s*\z/.freeze
  FINDING = %w[severity file line side claim impact evidence suggested_fix].freeze

  # A Code Review summary has one line for each finding without a comment of its
  # own. The record of the review that posted it has them in full; the forge
  # text only says which review that is. Nil for any other comment.
  def listed_findings(body, number)
    head = body[SUMMARY, 1] or return
    # A second review of a head finds the summary there and posts none.
    review = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--json', '--metadata-field', "bf.head_sha=#{head}",
                                '--metadata-field', "bf.change_number=#{number}")).
      select { |row| row.dig('metadata', 'bf.review_watch') && row.dig('metadata', 'bf.posted').to_s == 'true' }.
      min_by { |row| row['created_at'].to_s }
    return unless review && /\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z/.match?(review.fetch('id'))
    path = File.join(@city, '.gc/bulletfarm/reviews', @name, review.fetch('id'), 'report.json')
    return unless File.file?(path) && !File.symlink?(path)
    report = JSON.parse(File.read(path))
    listed = Array(report['findings']).select { |finding| finding['listed'] }.map { |finding| finding.slice(*FINDING) }
    listed unless report['head_sha'] != head || listed.empty?
  end

  def verify_change(number)
    change = forge('bf_forge_get_pr', number.to_s)
    raise 'original change moved or closed; refresh the published run' unless change['state'] == 'open' &&
      change['number'] == number && change['url'] == field('pr_url') && change['source_branch'] == @branch &&
      change['target_branch'] == field('target') && change['head_sha'] == field('published_head')
  end

  def apply(ids, digest)
    raise 'select one or more distinct comment IDs' if ids.empty? || ids.uniq.size != ids.size
    data = snapshot
    raise 'review feedback changed; read it again before applying' unless data['snapshot'] == digest
    indexed = data.fetch('comments').map { |c| [c.fetch('id'), c] }.to_h
    selected = ids.sort.map { |id| indexed.fetch(id) { raise "unknown review comment #{id}" } }
    bytes = JSON.pretty_generate(data.merge('comments' => selected)) + "\n"
    dir = File.join(@city, '.gc/bulletfarm/receipts', @run)
    FileUtils.mkdir_p(dir, mode: 0700)
    file = File.join(dir, "feedback-#{Digest::SHA256.hexdigest(bytes)}.json")
    Tempfile.create(['.feedback-', '.json'], dir) do |tmp|
      tmp.write(bytes)
      tmp.flush
      File.rename(tmp.path, file)
    end
    note = "Address the selected review comments for #{field('pr_url')} at #{data.fetch('headSha')}. " \
      "Read the selected comments in #{file}. Verify each request against the code, spec and rig rules before editing."
    note += ' The findings a Code Review summary lists on one line are there in full, under findings.' if selected.any? { |c| c['findings'] }
    reopen(note, [], expected_head: data.fetch('headSha'))
  end
end

begin
  city, name, rig, base, json = ARGV.shift(5)
  ids, digest = [], nil
  OptionParser.new do |parser|
    parser.on('--snapshot DIGEST') { |value| digest = value }
    parser.on('--comment ID') { |value| ids << value }
  end.parse!(ARGV)
  raise OptionParser::InvalidArgument, 'expected a run ID' unless ARGV.size == 1
  runner = ReviewFeedback.new(city, name, rig, base, ARGV.first)
  out = ids.empty? && !digest ? runner.snapshot : runner.apply(ids, digest)
  if json == '1'
    puts JSON.generate(out)
  elsif out.key?('comments')
    puts "#{out['changeUrl']} at #{out['headSha']}", "Snapshot #{out['snapshot']}"
    out['comments'].each do |c|
      puts "#{c['id']}  #{c['author']}  #{[c['path'], c['line']].compact.join(':')}", c['body']
      puts "(rework gets the #{c['findings'].size} listed in full)" if c['findings']
    end
  else
    puts "Run #{out.fetch('run_id')}: #{out.fetch('phase')}"
  end
rescue OptionParser::ParseError => e
  warn "review-fixes: #{e.message}"; exit 2
rescue StandardError => e
  warn "review-fixes: #{e.message}"; exit 1
end
