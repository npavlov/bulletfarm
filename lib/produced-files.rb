# Which git-ignored files of a run's checkout the profile's own commands
# produced, so cleanup can tell build output from a file only a person or an
# agent can have put there (a local settings file, a database, notes).
#
# The evidence is what happened to the checkout while the commands ran, never
# a file's name. ProducedFiles.record wraps every run of install, checks and
# final checks (lib/profile.sh, the local build's install) and keeps what it
# saw in the worktree's own git directory, which goes with the worktree. A
# file counts as produced when:
#
# - it was not there before the commands and is there after them; or
# - it was a produced file nobody changed since, and the commands rewrote it; or
# - the commands emptied or replaced a directory above it and filled it again,
#   as a clean dependency install does.
#
# It stops counting as soon as its size, time or inode differs from what the
# commands left. Everything else is of unknown origin: a file that was there
# first stays unknown even when a command writes to it, because it may be a
# database or a settings file with somebody's data in it. While the operator's
# terminal is open in the checkout, a new file may be theirs, so none counts.
#
#   ruby produced-files.rb unknown TREE
#
# prints the ignored files of unknown origin as one line for a message, or
# nothing. Exit 2 when it cannot tell.
require 'digest'
require 'open3'

module ProducedFiles
  STORE = 'bulletfarm-produced'
  # Ignored paths a message names before it counts the rest.
  NAMED = 5

  Scan = Struct.new(:files, :directories)

  module_function

  # Runs the block, recording what it produced in TREE. Bookkeeping never
  # fails the commands: without it their files are of unknown origin.
  def record(tree)
    before = start(tree)
    yield
  ensure
    finish(tree, before) if before
  end

  def start(tree)
    store = store_path(tree) or return
    scan = scan(tree)
    {store: store, scan: scan, known: known(store, scan), attended: attended?(tree)}
  rescue StandardError => e
    warn "produced files: not recorded: #{e.message}"
    nil
  end

  def finish(tree, before)
    after = scan(tree)
    made = produced(before[:scan], after, before[:known], before[:attended] || attended?(tree))
    temporary = "#{before[:store]}.#{Process.pid}"
    File.binwrite(temporary, made.map { |path| "#{after.files[path]} #{path}\0".b }.join)
    File.rename(temporary, before[:store])
  rescue StandardError => e
    warn "produced files: not recorded: #{e.message}"
  end

  def produced(before, after, known, attended)
    refilled = refilled(before, after)
    # A file a command only moved elsewhere is not new.
    moved = before.files.reject { |path, id| known.key?(path) || after.files[path] == id }.invert
    after.files.keys.select do |path|
      next true if known.key?(path)
      next false if attended || moved.key?(after.files[path])
      !before.files.key?(path) || inside?(path, refilled)
    end
  end

  # Directories replaced by a new one, or whose entries are all gone or new.
  # A single replaced entry proves nothing: rewriting one file looks the same.
  def refilled(before, after)
    after.directories.select do |path, now|
      was = before.directories[path] or next
      was[:inode] != now[:inode] ||
        (was[:entries].size > 1 && was[:entries].none? { |name, ino| now[:entries][name] == ino })
    end
  end

  def inside?(path, directories)
    path = File.dirname(path)
    until path == '.'
      return true if directories.key?(path)
      path = File.dirname(path)
    end
    false
  end

  # The recorded files that are still as the commands left them.
  def known(store, scan)
    return {} unless File.file?(store)
    File.binread(store).split("\0").each_with_object({}) do |entry, found|
      id, path = entry.split(' ', 2)
      found[path] = true if scan.files[path] == id
    end
  end

  def unknown(tree)
    store = store_path(tree)
    scan = scan(tree)
    known = store ? known(store, scan) : {}
    scan.files.keys.reject { |path| known.key?(path) }
  end

  def describe(tree)
    left = unknown(tree)
    groups = ignored(tree).map { |entry| [entry, left.select { |path| path == entry || (entry.end_with?('/') && path.start_with?(entry)) }] }
    names = groups.reject { |_, paths| paths.empty? }.map do |entry, paths|
      first = paths.min_by { |path| [path.count('/'), path] }
      paths.size == 1 ? first : "#{entry} (#{paths.size} files, such as #{first})"
    end
    more = names.size - NAMED
    text = names.first(NAMED).join(', ') + (more > 0 ? " and #{more} more" : '')
    text.dup.force_encoding('UTF-8').scrub('?').gsub(/[[:cntrl:]]/, '?')
  end

  # The paths git reports as ignored; a directory ends with a slash.
  def ignored(tree)
    git(tree, 'status', '--porcelain', '-z', '--untracked-files=all', '--ignored=matching', '--ignore-submodules=none')
      .split("\0").select { |entry| entry.start_with?('!! ') }.map { |entry| entry[3..-1] }
  end

  # Every ignored file with its identity, and every directory that holds one.
  def scan(tree)
    found = Scan.new({}, {})
    pending = ignored(tree).map { |entry| entry.chomp('/') }
    until pending.empty?
      path = pending.pop
      begin
        stat = File.lstat(File.join(tree.b, path))
        unless stat.directory?
          found.files[path] = "#{stat.size}:#{stat.mtime.to_i}.#{stat.mtime.nsec}:#{stat.ino}"
          next
        end
        entries = Dir.children(File.join(tree.b, path)).map(&:b)
        pending.concat(entries.map { |name| "#{path}/#{name}" })
        inodes = entries.to_h { |name| [name, File.lstat(File.join(tree.b, path, name)).ino] }
        found.directories[path] = {inode: stat.ino, entries: inodes}
      rescue Errno::ENOENT
        next # Gone since it was listed.
      end
    end
    found
  end

  # Only a linked worktree is ever cleaned up, and only it has a git directory
  # of its own.
  def store_path(tree)
    own, common = git(tree, 'rev-parse', '--path-format=absolute', '--git-dir', '--git-common-dir').split("\n")
    File.join(own, STORE) unless own == common
  end

  # Whether the run's terminal (commands/terminal/run.sh names its session) is
  # open on this checkout.
  def attended?(tree)
    path = File.realpath(tree)
    run = File.basename(File.dirname(path))
    key = Digest::SHA1.hexdigest("blob #{path.bytesize}\0#{path}")[0, 12]
    system('tmux', 'has-session', '-t', "=bulletfarm-#{run}-#{key}", out: File::NULL, err: File::NULL) == true
  end

  def git(tree, *args)
    out, err, status = Open3.capture3('git', '-C', tree, *args, binmode: true)
    raise(err.strip.empty? ? "git #{args.first} failed" : err.strip) unless status.success?
    out
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    mode, tree = ARGV
    raise ArgumentError, 'expected unknown TREE' unless mode == 'unknown' && ARGV.size == 2 && File.directory?(tree)
    text = ProducedFiles.describe(tree)
    puts text unless text.empty?
  rescue StandardError => e
    warn "produced files: #{e.message}"
    exit 2
  end
end
