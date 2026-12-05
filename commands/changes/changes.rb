require 'json'
require 'open3'

ID = /\A[a-z0-9][a-z0-9-]*\z/
SHA = /\A[0-9a-f]{40}([0-9a-f]{24})?\z/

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

def binary_paths(tree, base)
  output = capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-textconv', '--numstat', '-z', '-M', base, '--')
  fields = nul_fields(output)
  paths = {}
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
    paths[path] = added == '-' && deleted == '-'
  end
  paths
end

def untracked_paths(tree)
  capture('git', '-C', tree, 'ls-files', '--others', '--exclude-standard', '-z').split("\0").reject(&:empty?)
end

def untracked_patch(tree, path)
  capture('git', 'diff', '--no-index', '--no-ext-diff', '--no-textconv', '--no-color', '--', '/dev/null', path,
          chdir: tree, allow_diff: true)
end

def patch_for(tree, base, change)
  if change['tracked']
    paths = [change['oldPath'], change['path']].reject(&:empty?).uniq
    capture('git', '-C', tree, 'diff', '--no-ext-diff', '--no-textconv', '--no-color', '-M', base, '--', *paths)
  else
    untracked_patch(tree, change['path'])
  end
end

begin
  run, name, rig, base_dir, selected_path = ARGV
  raise 'invalid run id' unless ID.match?(run.to_s)
  raise 'invalid rig or worktree base' if name.to_s.empty? || rig.to_s.empty? || base_dir.to_s.empty?
  rows = JSON.parse(STDIN.read)
  row = rows.is_a?(Array) ? rows.find { |item| item['id'] == run } : rows
  raise "run #{run} not found" unless row.is_a?(Hash) && row['id'] == run && row['issue_type'] == 'convoy'
  metadata = row['metadata'].is_a?(Hash) ? row['metadata'] : {}
  raise "run #{run} not found on rig #{name}" unless metadata['bf.rig'] == name

  is_feature = %w[full direct].include?(metadata['bf.flow'])
  is_qa = ID.match?(metadata['bf.qa_source'].to_s) && SHA.match?(metadata['bf.qa_head'].to_s)
  baseline = is_feature ? metadata['bf.implementation_base'].to_s : is_qa ? metadata['bf.qa_head'].to_s : ''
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

  changes = tracked_changes(tree, baseline)
  binaries = binary_paths(tree, baseline)
  changes.each { |change| change['binary'] = binaries.fetch(change['path'], false) }
  untracked_paths(tree).each do |path|
    patch = untracked_patch(tree, path)
    changes << { 'path' => path, 'oldPath' => '', 'status' => 'added', 'binary' => patch.match?(/(^|\n)Binary files /), 'tracked' => false }
  end
  changes.sort_by! { |change| change['path'] }
  response['state'] = changes.empty? ? 'empty' : 'ready'
  response['files'] = changes.map { |change| change.reject { |key, _| key == 'tracked' } }
  unless selected_path.to_s.empty?
    selected = changes.find { |change| change['path'] == selected_path }
    raise "path is not changed in run #{run}: #{selected_path}" unless selected
    patch = patch_for(tree, baseline, selected)
    selected['binary'] = true if patch.match?(/(^|\n)Binary files /) || patch.include?("\nGIT binary patch\n")
    response['selected'] = selected.reject { |key, _| key == 'tracked' }.merge('patch' => patch)
  end
  puts JSON.generate(response)
rescue JSON::ParserError, ArgumentError => e
  warn "changes: #{e.message}"
  exit 2
rescue StandardError => e
  warn "changes: #{e.message}"
  exit 2
end
