require 'fileutils'
require 'open3'
require 'pathname'
require 'uri'

# Spec paths always refer to the fetched target revision of the rig. A link is
# preserved as source.md for the harness to open with its own credentials.
class RunSpec
  attr_reader :reference

  def initialize(rig, reference, revision)
    @rig = File.realpath(rig)
    @revision = revision
    if reference.match?(/\Ahttps?:\/\//i)
      url = URI.parse(reference)
      raise 'spec link needs a host and no embedded credentials' unless url.host && !url.userinfo
      @reference, @kind = reference, :link
      return
    end
    raise 'expected a spec folder, Markdown file or HTTP link' if reference.empty? || reference.include?("\0")
    path = Pathname.new(File.expand_path(reference, @rig))
    source_root = File.expand_path(rig)
    if reference == source_root || reference.start_with?(source_root + '/')
      path = Pathname.new(File.join(@rig, reference.delete_prefix(source_root).sub(%r{\A/}, '')))
    end
    @reference = path.relative_path_from(Pathname.new(@rig)).to_s
    raise 'spec path must be in the rig' if @reference.split('/').include?('..') || @reference.split('/').include?('.git')
    object = @reference == '.' ? "#{revision}^{tree}" : "#{revision}:#{@reference}"
    kind, status = Open3.capture2('git', '-C', @rig, 'cat-file', '-t', object, err: File::NULL)
    raise "spec does not exist on the target branch: #{@reference}" unless status.success?
    if kind.strip == 'tree'
      paths, ok = Open3.capture2('git', '-C', @rig, 'ls-tree', '-r', '-z', object)
      raise 'cannot list the spec folder' unless ok.success?
      entries = paths.split("\0").map { |v| v.split("\t", 2) }
      raise 'spec folder must include at least one source file' unless entries.any? { |mode, name| mode.start_with?('100') && name != 'design.md' }
      @kind = :folder
    elsif kind.strip == 'blob' && @reference.match?(/\.md\z/i)
      @kind = :markdown
    else
      raise 'a standalone spec must be a Markdown file'
    end
  end

  def directory(run)
    @kind == :folder ? @reference : File.join('specs', run)
  end

  def prepare(tree, run)
    path = File.join(tree, directory(run))
    if @kind == :folder
      raise 'spec folder resolves outside the run worktree' unless File.realpath(path) == File.expand_path(path)
      return
    end
    filename = @kind == :link ? 'source.md' : File.basename(@reference)
    # Reserve design.md for the Architect even if the source file has that name.
    filename = 'spec.md' if filename == 'design.md'
    bytes = if @kind == :link
      @reference + "\n"
    else
      source = File.join(tree, @reference)
      raise 'spec must be a regular file inside the worktree' if File.symlink?(source) || File.realpath(source) != File.expand_path(source)
      File.binread(source)
    end
    root = File.dirname(path)
    raise 'generated spec directory traverses a symlink' if File.symlink?(root) || File.symlink?(path)
    FileUtils.mkdir_p(path)
    file = File.join(path, filename)
    raise 'generated spec folder already contains another source' unless (Dir.children(path) - [filename]).empty?
    if File.exist?(file) || File.symlink?(file)
      raise 'generated spec source differs' unless !File.symlink?(file) && File.file?(file) && File.binread(file) == bytes
    else
      File.open(file, 'wbx') { |f| f.write(bytes) }
    end
    relative = File.join(directory(run), filename)
    git = ['git', '-C', tree, '--literal-pathspecs']
    raise 'could not stage the generated spec source' unless system(*git, 'add', '--', relative, out: File::NULL)
    return if system(*git, 'diff', '--cached', '--quiet', '--', relative)
    raise 'could not commit the generated spec source' unless system(*git,
      '-c', 'user.name=Bullet Farm', '-c', 'user.email=noreply@users.noreply.github.com',
      'commit', '--only', '-qm', "Record spec source for #{run}", '--', relative)
  end
end
