# frozen_string_literal: true

# What a review after an earlier one of the same change covers. checkout.sh
# runs this on inputs it has not published yet:
#
#   previous.rb STAGE EARLIER_WORKSPACE EARLIER_REVIEW EARLIER_HEAD HANDOFF_DIGEST HEAD URL REF [true]
#
# The last argument says that the operator asked for a full review.
# STAGE/scope.json says "changes" or "full", and why a review is full. For
# "changes", STAGE/previous/ has the earlier review's confirmed findings
# (findings.json), the diff between the two heads (changes.patch) and its paths
# (changes.json). Whatever cannot be established makes the review a full one;
# it never fails it. STAGE/followed.json is for the publication gate, whatever
# the review covers: which forge thread each earlier finding has and where its
# line is now.
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'

class PreviousReview
  # The review covers the whole change; the message is the reason.
  class Full < StandardError; end

  # How far back the branch is searched for the earlier head. A head further
  # back counts as rebased away.
  HISTORY = 200
  ASKED = 'the operator asked for a full review'

  def initialize(stage, workspace, review, previous, digest, head, url, ref, asked = '')
    @asked = asked == 'true'
    @stage, @workspace, @review, @previous, @digest, @head, @url, @ref = stage, workspace, review, previous, digest, head, url, ref
    @inputs = File.join(workspace, 'inputs')
  end

  def prepare
    findings = earlier_findings
    Dir.mktmpdir('bf-review-') do |scratch|
      @scratch = scratch
      open_store
      File.write(File.join(@stage, 'followed.json'), JSON.generate(followed(findings)))
      raise Full, ASKED if @asked
      trees = [@previous, @head].zip([@inputs, @stage]).map { |head, dir| target_tree(head, File.join(dir, 'diff.patch')) }
      # The paths the target branch changed between the two reviews.
      moved = differing(*trees)
      paths = changed_paths(@inputs) | changed_paths(@stage)
      shared = moved & paths
      # Files whose diff could not be undone: where their target stood is unknown.
      unknown = shared & ((changed_paths(@inputs) - differing("#{@previous}^{tree}", trees[0])) |
                          (changed_paths(@stage) - differing("#{@head}^{tree}", trees[1])))
      raise Full, "the target branch changed files of this change: #{names(shared - unknown)}" unless (shared - unknown).empty?
      raise Full, "the forge has no text diff of files that changed since: #{names(unknown)}" unless unknown.empty?
      # A moved target shows up between the two heads too; it is not the change.
      only = moved.empty? ? [] : ['--', *paths]
      patch = compare('--patch', '--src-prefix=a/', '--dst-prefix=b/', *only)
      raise Full, 'the branch was rebased and its diff changed' unless moved.empty? || patch.empty? || descends?
      save(findings, patch, touched(compare('--name-status', '-z', *only)))
    end
    scope('changes', previous_review: @review, previous_head: @previous)
  rescue Full => e
    scope('full', reason: @asked ? ASKED : e.message)
  rescue StandardError => e
    warn "previous.rb: #{e.message}"
    FileUtils.rm_rf(File.join(@stage, 'previous'))
    scope('full', reason: @asked ? ASKED : 'the changes since the earlier review could not be worked out')
  end

  def scope(kind, fields)
    File.write(File.join(@stage, 'scope.json'), JSON.generate({scope: kind}.merge(fields)))
  end

  # Only what the earlier review's own gate verified, never its verdict on the
  # rest of the change.
  def earlier_findings
    path = File.join(@workspace, 'handoff.json')
    raise Full, "the files of the earlier review #{@review} are gone" unless File.file?(path) && File.directory?(@inputs)
    handoff = JSON.parse(File.binread(path))
    unless Digest::SHA256.hexdigest(JSON.generate(handoff)) == @digest && handoff['head_sha'] == @previous
      raise Full, "the findings of the earlier review #{@review} do not match its record"
    end
    handoff.fetch('findings')
  end

  # For each earlier finding, in its order: the key its forge thread was posted
  # with, if it has one, and the position of its line in the new head.
  def followed(findings)
    path = File.join(@workspace, 'report.json')
    report = File.file?(path) ? JSON.parse(File.read(path)) : {}
    renames = touched(compare('--name-status', '-z', '--', *(changed_paths(@inputs) | changed_paths(@stage))))
    findings.map { |finding| {key: thread_key(report, finding), at: position(finding, renames)} }
  end

  # A report written before findings had a key names it on the comment.
  def thread_key(report, finding)
    row = Array(report['findings']).find { |item| finding.all? { |key, value| item[key] == value } }
    return row['key'] if row && row['key']
    comment = Array(report['comments']).find do |item|
      item.values_at('side', 'line') == finding.values_at('side', 'line') && item['body'].to_s.include?(finding['claim'])
    end
    comment && comment['key']
  end

  # Nil when the line changed or went, or was a removed one.
  def position(finding, renames)
    file, line, side = finding.values_at('file', 'line', 'side')
    return unless side == 'new'
    row = renames.find { |item| item[:old_path] == file }
    return {file: file, line: line, side: side} unless row
    hunks = git('--git-dir', @store, 'diff', '--text', '--no-ext-diff', '--no-textconv', '--no-color', '--unified=0',
                "#{@previous}:#{file}", "#{@head}:#{row[:path]}")
    offset = 0
    hunks.scan(/^@@ -(\d+)(?:,(\d+))? \+\d+(?:,(\d+))? @@/n) do |from, removed, added|
      from, removed, added = from.to_i, (removed || 1).to_i, (added || 1).to_i
      # A hunk that only adds stands after its line.
      break if removed.zero? ? from >= line : from > line
      return if line < from + removed
      offset += added - removed
    end
    {file: row[:path], line: line + offset, side: side}
  rescue RuntimeError
    nil # The file is gone.
  end

  def git(*args, env: {}, input: nil)
    out, err, status = Open3.capture3(env, 'git', *args, stdin_data: input.to_s, binmode: true)
    raise "git #{args.find { |arg| arg.match?(/\A[a-z]/) }} exited #{status.exitstatus}: #{err.strip}" unless status.success?
    out
  end

  # A bare store that reads the objects of both checkouts and writes to
  # neither. A change cannot hide lines from the comparison: attributes that
  # call a text file binary do not apply here.
  def open_store
    @store = File.join(@scratch, 'store')
    git('init', '-q', '--bare', @store)
    FileUtils.mkdir_p(File.join(@store, 'info'))
    File.write(File.join(@store, 'info', 'attributes'), "* !diff\n")
    objects = [@stage, @inputs].map { |dir| File.join(dir, 'checkout', '.git', 'objects') }
    File.write(File.join(@store, 'objects', 'info', 'alternates'), objects.map { |dir| "#{File.realpath(dir)}\n" }.join)
  end

  def compare(*args)
    git('--git-dir', @store, '--literal-pathspecs', 'diff', '--no-ext-diff', '--no-textconv', '--no-color', '--find-renames',
        *args.take_while { |arg| arg != '--' }, "#{@previous}^{tree}", "#{@head}^{tree}", *args.drop_while { |arg| arg != '--' })
  end

  def differing(before, after)
    lines(git('--git-dir', @store, 'diff', '--name-only', '--no-renames', '-z', before, after))
  end

  # A head without its own diff is the target it was compared with.
  def target_tree(head, patch)
    env = {'GIT_INDEX_FILE' => File.join(@scratch, "index-#{head}")}
    git('--git-dir', @store, 'read-tree', "#{head}^{tree}", env: env)
    text = appliable(File.binread(patch))
    git('--git-dir', @store, 'apply', '--reverse', '--cached', '--whitespace=nowarn', '-', env: env, input: text) unless text.empty?
    git('--git-dir', @store, 'write-tree', env: env).strip
  end

  # The patch git can undo. A section without text (a binary file, one the
  # forge left out) is dropped, so its file stays as it is at the head. A diff
  # the forge adapter assembled lacks the header
  # lines that make a file new, deleted or renamed.
  def appliable(patch)
    patch.split(/^(?=diff --git )/n).map do |section|
      header, hunks = section.split(/^(?=@@ )/n, 2)
      extended = header.match?(/^(?:new file|deleted file|old|new) mode |^rename from /n)
      next if header.match?(/^(?:Binary files |GIT binary patch)/n) || (hunks.nil? && !extended)
      next section if extended
      from, to = header[/^--- (.*)$/n, 1], header[/^\+\+\+ (.*)$/n, 1]
      extra = if from == '/dev/null' then "new file mode 100644\n"
              elsif to == '/dev/null' then "deleted file mode 100644\n"
              elsif from && to && from.sub(%r{\A"?a/}n, '') != to.sub(%r{\A"?b/}n, '')
                "rename from #{from.sub(%r{\Aa/}n, '')}\nrename to #{to.sub(%r{\Ab/}n, '')}\n"
              end
      extra ? section.sub(/\n/n) { "\n#{extra}" } : section
    end.compact.join
  end

  # Both sides of every file a review saw changed.
  def changed_paths(inputs)
    JSON.parse(File.read(File.join(inputs, 'changes.json'))).flat_map { |row| row.values_at('path', 'old_path') }.compact.uniq
  end

  def touched(status)
    fields = lines(status)
    rows = []
    until fields.empty?
      kind, old = fields.shift(2)
      rows << {path: kind.match?(/\A[RC]/) ? fields.shift : old, old_path: old}
    end
    rows
  end

  # Whether the branch still contains the earlier head. Commits alone are
  # enough, so files are not downloaded.
  def descends?
    history = File.join(@scratch, 'history')
    git('init', '-q', '--bare', history)
    git('--git-dir', history, 'remote', 'add', 'origin', @url)
    git('--git-dir', history, 'fetch', '--quiet', '--no-tags', '--filter=tree:0', "--depth=#{HISTORY}", 'origin', @ref)
    git('--git-dir', history, 'rev-list', 'FETCH_HEAD').split.include?(@previous)
  end

  def save(findings, patch, paths)
    dir = File.join(@stage, 'previous')
    FileUtils.mkdir_p(dir)
    File.binwrite(File.join(dir, 'changes.patch'), patch)
    File.write(File.join(dir, 'changes.json'), JSON.generate(paths))
    File.write(File.join(dir, 'findings.json'), JSON.generate(findings))
  end

  def lines(text)
    text.dup.force_encoding('UTF-8').split("\0")
  end

  # File names come from the change: keep them short and on one line.
  def names(paths)
    shown = paths.sort.first(3).map { |path| path.scrub('?').gsub(/[[:cntrl:]]/, '?')[0, 120] }.join(', ')
    paths.size > 3 ? "#{shown} and #{paths.size - 3} more" : shown
  end
end

PreviousReview.new(*ARGV).prepare if $PROGRAM_NAME == __FILE__
