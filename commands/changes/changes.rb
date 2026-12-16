require 'json'
require 'open3'

ID = /\A[a-z0-9][a-z0-9-]*\z/
SHA = /\A[0-9a-f]{40}([0-9a-f]{24})?\z/
# A patch larger than this is cut at its last whole line and marked truncated.
PATCH_CAP = 1024 * 1024
# git diff -U for context=all: more lines than a patch under the cap can hold.
ALL_CONTEXT = 1_000_000

def capture(*args, chdir: nil, allow_diff: false)
  options = {}
  options[:chdir] = chdir if chdir
  out, err, status = Open3.capture3(*args, options)
  return out if status.success? || (allow_diff && status.exitstatus == 1)
  raise [err.strip, out.strip].reject(&:empty?).join("\n")
end

def nul_fields(output)
  output.split("\0", -1)
end

def tracked_changes(tree, base)
  output = capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-textconv', '--name-status', '-z', '-M', base, '--')
  fields = nul_fields(output)
  changes = []
  until fields.empty?
    status = fields.shift.to_s
    break if status.empty?
    case status
    when /\AR\d+\z/
      old_path = fields.shift
      path = fields.shift
      raise 'invalid rename from git' unless old_path && path
      changes << { 'path' => path, 'oldPath' => old_path, 'status' => 'renamed', 'binary' => false, 'tracked' => true }
    else
      path = fields.shift
      raise 'invalid path from git' unless path
      kind = status.start_with?('A') ? 'added' : status.start_with?('D') ? 'deleted' : 'modified'
      changes << { 'path' => path, 'oldPath' => '', 'status' => kind, 'binary' => false, 'tracked' => true }
    end
  end
  changes
end

# Added and removed line counts per path from numstat; nil marks a binary file.
def line_counts(tree, base)
  output = capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-textconv', '--numstat', '-z', '-M', base, '--')
  fields = nul_fields(output)
  counts = {}
  until fields.empty?
    record = fields.shift.to_s
    break if record.empty?
    added, deleted, path = record.split("\t", 3)
    raise 'invalid numstat from git' unless added && deleted && path
    if path.empty?
      old_path = fields.shift
      path = fields.shift
      raise 'invalid rename numstat from git' unless old_path && path
    end
    counts[path] = added == '-' && deleted == '-' ? nil : [added.to_i, deleted.to_i]
  end
  counts
end

# Tracked paths whose index or worktree content differs from HEAD. Renames are
# not paired here, so both sides of an uncommitted rename are listed.
def uncommitted_paths(tree)
  capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-renames', '--name-only', '-z', 'HEAD', '--')
    .split("\0").reject(&:empty?)
end

def untracked_paths(tree)
  capture('git', '-C', tree, 'ls-files', '--others', '--exclude-standard', '-z').split("\0").reject(&:empty?)
end

def head_commit(tree)
  capture('git', '-C', tree, 'rev-parse', '--verify', 'HEAD^{commit}').strip
end

# The checked-out branch, or empty for a detached HEAD.
def branch_name(tree)
  out, _, status = Open3.capture3('git', '-C', tree, 'symbolic-ref', '--short', '-q', 'HEAD')
  status.success? ? out.strip : ''
end

def untracked_patch(tree, path, context = 3)
  capture('git', 'diff', '--no-index', '--no-ext-diff', '--no-textconv', '--no-color', "-U#{context}", '--', '/dev/null', path,
          chdir: tree, allow_diff: true)
end

def patch_for(tree, base, change, context)
  if change['tracked']
    paths = [change['oldPath'], change['path']].reject(&:empty?).uniq
    capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-textconv', '--no-color', '-M', "-U#{context}", base, '--', *paths)
  else
    untracked_patch(tree, change['path'], context)
  end
end

def binary_patch?(patch)
  patch.match?(/(^|\n)Binary files /) || patch.include?("\nGIT binary patch\n")
end

def patch_counts(patch)
  added = 0
  removed = 0
  patch.each_line do |line|
    next if line.start_with?('+++ ', '--- ')
    added += 1 if line.start_with?('+')
    removed += 1 if line.start_with?('-')
  end
  [added, removed]
end

# Lines of context around each change: 3 by default, 3 to 500, or all.
def context_lines(value)
  return 3 if value.empty?
  return ALL_CONTEXT if value == 'all'
  raise 'invalid context: use 3 to 500 lines, or all' unless value.match?(/\A\d{1,3}\z/) && value.to_i.between?(3, 500)
  value.to_i
end

# Text for JSON: bytes that are not UTF-8 become replacement characters.
def text(value)
  value.dup.force_encoding(Encoding::UTF_8).scrub
end

# A patch above PATCH_CAP is cut at its last whole line; also returns its full line count.
def capped(patch)
  return [patch, nil] if patch.bytesize <= PATCH_CAP
  lines = patch.count("\n") + (patch.end_with?("\n") ? 0 : 1)
  cut = patch.byteslice(0, PATCH_CAP)
  last = cut.rindex("\n")
  [last ? cut[0..last] : '', lines]
end

def public_fields(change)
  change.reject { |key, value| key == 'tracked' || value.nil? }
end

begin
  run, name, rig, base_dir, selected_path, context_arg = ARGV
  raise 'invalid run id' unless ID.match?(run.to_s)
  raise 'invalid rig or worktree base' if name.to_s.empty? || rig.to_s.empty? || base_dir.to_s.empty?
  context = context_lines(context_arg.to_s)
  rows = JSON.parse(STDIN.read)
  row = rows.is_a?(Array) ? rows.find { |item| item['id'] == run } : rows
  raise "run #{run} not found" unless row.is_a?(Hash) && row['id'] == run && row['issue_type'] == 'convoy'
  metadata = row['metadata'].is_a?(Hash) ? row['metadata'] : {}
  raise "run #{run} not found on rig #{name}" unless metadata['bf.rig'] == name

  is_feature = %w[full direct].include?(metadata['bf.flow'])
  is_qa = ID.match?(metadata['bf.qa_source'].to_s) && SHA.match?(metadata['bf.qa_head'].to_s)
  # Rework starts the implementation again from the published head. The change
  # a person reviews is still everything since the run's starting commit.
  implementation = metadata['bf.implementation_base'].to_s
  implementation = metadata['bf.start_commit'].to_s if metadata['bf.rework_generation'].to_i.positive? && SHA.match?(metadata['bf.start_commit'].to_s)
  # An update merged that target commit into the run: its changes are not the run's.
  implementation = metadata['bf.update_target'] if SHA.match?(metadata['bf.update_target'].to_s)
  baseline = is_feature ? implementation : is_qa ? metadata['bf.qa_head'].to_s : ''
  response = { 'runId' => run, 'state' => 'baseline_unavailable', 'baseCommit' => '', 'worktree' => '', 'files' => [] }
  unless SHA.match?(baseline)
    puts JSON.generate(response)
    exit 0
  end
  response['baseCommit'] = baseline
  tree = capture('/bin/bash', '-c', '. "$1/worktree.sh"; _bf_worktree_path "$2" "$3" "$4/run"',
                 'changes-worktree', File.expand_path('../../lib', __dir__), rig, base_dir, run).strip
  response['worktree'] = tree
  owned = system('/bin/bash', '-c', '. "$1/worktree.sh"; _bf_worktree_owned "$2" "$3" "bulletfarm/run-$4"',
                 'changes-owned', File.expand_path('../../lib', __dir__), rig, tree, run, out: File::NULL, err: File::NULL)
  unless owned
    response['state'] = 'worktree_unavailable'
    puts JSON.generate(response)
    exit 0
  end
  # Verify the immutable baseline is a commit in this repository, not an
  # arbitrary revision expression supplied by metadata.
  actual_base = capture('git', '-C', tree, 'rev-parse', '--verify', "#{baseline}^{commit}").strip
  raise 'recorded baseline does not match its commit' unless actual_base == baseline

  response['headCommit'] = head_commit(tree)
  response['branch'] = branch_name(tree)
  changes = tracked_changes(tree, baseline)
  counts = line_counts(tree, baseline)
  pending = uncommitted_paths(tree)
  changes.each do |change|
    numbers = counts.fetch(change['path'], [0, 0])
    change['binary'] = numbers.nil?
    change['added'], change['removed'] = numbers
    uncommitted = pending.include?(change['path']) || (!change['oldPath'].empty? && pending.include?(change['oldPath']))
    change['scope'] = uncommitted ? 'uncommitted' : 'committed'
  end
  untracked_paths(tree).each do |path|
    patch = untracked_patch(tree, path)
    binary = binary_patch?(patch)
    added, removed = binary ? [nil, nil] : patch_counts(patch)
    changes << { 'path' => path, 'oldPath' => '', 'status' => 'added', 'binary' => binary, 'tracked' => false,
                 'added' => added, 'removed' => removed, 'scope' => 'untracked' }
  end
  changes.sort_by! { |change| change['path'] }
  response['state'] = changes.empty? ? 'empty' : 'ready'
  response['files'] = changes.map { |change| public_fields(change) }
  response['totals'] = { 'files' => changes.length,
                         'added' => changes.sum { |change| change['added'].to_i },
                         'removed' => changes.sum { |change| change['removed'].to_i } }
  unless selected_path.to_s.empty?
    selected = changes.find { |change| change['path'] == selected_path }
    raise "path is not changed in run #{run}: #{selected_path}" unless selected
    patch, lines = capped(text(patch_for(tree, baseline, selected, context)))
    if binary_patch?(patch)
      selected['binary'] = true
      selected['added'] = selected['removed'] = nil
    end
    response['selected'] = public_fields(selected).merge('patch' => patch)
    response['selected'].merge!('truncated' => true, 'lines' => lines) if lines
  end
  puts JSON.generate(response)
rescue JSON::ParserError, ArgumentError => e
  warn "changes: #{e.message}"
  exit 2
rescue StandardError => e
  warn "changes: #{e.message}"
  exit 2
end
