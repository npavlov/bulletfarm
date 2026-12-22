# Which instruction files Claude Code gives an agent besides the rig's own.
#
#   ROOTS | agent-isolation.rb write CITY         keep files above the rigs and
#                                                 worktree bases out of agents
#   ROOTS | agent-isolation.rb leaks CITY         print the ones not kept out
#   agent-isolation.rb probe CITY BASE COMMAND... ask Claude Code itself
#
# ROOTS are lines "rig<TAB>DIR" and "base<TAB>DIR" (lib/agent-isolation.sh).
#
# Claude Code reads CLAUDE.md, AGENTS.md and .claude/rules in the working
# directory and in every directory above it. All of them count as project files,
# so --setting-sources project does not leave them out: under the operator's
# home that includes ~/.claude/CLAUDE.md. Its setting claudeMdExcludes does. gc
# merges <city>/.claude/settings.json into the file it starts agents with.
require 'fileutils'
require 'json'
require 'open3'
require 'shellwords'
require 'tempfile'
require 'timeout'
require 'tmpdir'

Encoding.default_external = Encoding::UTF_8

class AgentIsolation
  FILES = %w[CLAUDE.md CLAUDE.local.md AGENTS.md .claude/CLAUDE.md .claude/AGENTS.md].freeze
  RULES = '.claude/rules'.freeze
  PROBE_SECONDS = 30
  # Tools of Claude Code that no role uses, about 18,000 tokens of every
  # request (2.1.355): pages published to the operator's claude.ai account,
  # charts for a person in the session, questions nobody is there to answer.
  UNUSED_TOOLS = %w[AskUserQuestion ReportFindings ScheduleWakeup Workflow].freeze
  # Tools that act on the operator's Claude account or devices. Agents read
  # untrusted text and get nothing of the operator's own.
  ACCOUNT_TOOLS = %w[PushNotification RemoteTrigger SavePlugin SendToProject SendToProjectContext].freeze
  UNUSED_PLUGIN = 'cc-plugin-easel@builtin'.freeze
  MANAGED = ['/Library/Application Support/ClaudeCode', '/etc/claude-code'].freeze

  def initialize(city)
    @settings = File.join(city, '.claude', 'settings.json')
    # What gc reads when that file does not exist; creating it would hide this.
    @legacy = File.join(city, 'hooks', 'claude.json')
  end

  def read_roots(lines)
    roots = lines.map { |line| line.chomp.split("\t", 2) }.select { |_, dir| dir.to_s.start_with?('/') }
    @rigs = roots.select { |kind, _| kind == 'rig' }.map { |_, dir| top(dir) }.uniq
    bases = roots.select { |kind, _| kind == 'base' }.map { |_, dir| physical(dir) }
    above = @rigs.flat_map { |dir| ancestors(File.dirname(dir)) } + bases.flat_map { |dir| ancestors(dir) }
    # A directory inside one rig can lie above another: its rules are the rig's.
    @above = above.uniq.reject { |dir| @rigs.any? { |rig| dir == rig || dir.start_with?(rig + '/') } }
  end

  def write
    current = settings
    ours = @rigs.flat_map { |dir| patterns(dir) }
    excludes = (excluded(current) - ours) | @above.flat_map { |dir| patterns(dir) }
    wanted = without_unused_tools(current).merge('claudeMdExcludes' => excludes)
    return if wanted == current
    FileUtils.mkdir_p(File.dirname(@settings))
    Tempfile.create('.settings-', File.dirname(@settings)) do |tmp|
      tmp.write(JSON.pretty_generate(wanted) + "\n")
      tmp.flush
      tmp.chmod(File.exist?(@settings) ? File.stat(@settings).mode & 0o777 : 0o644)
      File.rename(tmp.path, @settings)
    end
    puts "#{@settings} keeps instruction files outside the rig, such as ~/.claude/CLAUDE.md, and tools no role uses or that act on your Claude account out of its agents"
  end

  def leaks
    excludes = excluded(settings)
    @above.flat_map { |dir| present(dir) }.each do |file|
      puts file unless excludes.any? { |pattern| match?(pattern, file) }
    end
  end

  # Start Claude Code as an agent starts, in a new directory where the run
  # worktrees go, and print each instruction file it loads from elsewhere. A
  # hook refuses the prompt, so no model is asked; the endpoints are unusable in
  # case hooks are off. Exit 3: it did not name the probe's own file either.
  def probe(base, command)
    base = physical(base)
    Dir.mktmpdir('.bulletfarm-preflight-', base) do |dir|
      Dir.mktmpdir('bf-instructions-') do |log|
        File.write(File.join(dir, 'CLAUDE.md'), "Probe.\n")
        start = run(dir, command + ['--no-session-persistence', '--settings', JSON.generate(probe_settings(log)),
                                    '--output-format', 'stream-json', '--verbose', '-p', 'probe'])
        loaded = Dir.children(log).map { |name| JSON.parse(File.read(File.join(log, name))) rescue nil }.compact
        # An organisation's own file cannot be left out, and is not the operator's.
        files = loaded.reject { |entry| entry['memory_type'] == 'Managed' }.map { |entry| entry['file_path'].to_s }.uniq
        own, foreign = files.partition { |file| physical(file).start_with?(dir + '/') }
        foreign = foreign.sort + (start ? added(start) : [])
        puts foreign
        exit 3 if foreign.empty? && (own.empty? || start.nil?)
      end
    end
  end

  private

  def probe_settings(log)
    record = %(cat > "$(mktemp #{Shellwords.escape(log)}/XXXXXX)")
    hook = ->(line) { [{'hooks' => [{'type' => 'command', 'command' => line}]}] }
    {'claudeMdExcludes' => excluded(settings),
     'hooks' => {'InstructionsLoaded' => hook[record], 'UserPromptSubmit' => hook['exit 2']}}
  end

  # Each key is left alone once it is set: a city whose operator wants one of
  # these tools sets enableArtifact or the plugin to true, or allows the tool.
  def without_unused_tools(current)
    plugins = current['enabledPlugins'] || {}
    permissions = current['permissions'] || {}
    raise "enabledPlugins and permissions in #{@settings} must be objects" unless plugins.is_a?(Hash) && permissions.is_a?(Hash)
    denied = Array(permissions['deny'])
    denied |= (UNUSED_TOOLS + ACCOUNT_TOOLS) - Array(permissions['allow'])
    {'enableArtifact' => false}.merge(current).merge(
      'enabledPlugins' => {UNUSED_PLUGIN => false}.merge(plugins),
      'permissions' => permissions.merge('deny' => denied))
  end

  # Plugins and MCP servers a session starts with, but for Claude Code's own
  # and the ones the machine's administrator manages.
  def added(start)
    plugins = Array(start['plugins']).map { |plugin| (plugin['source'] || plugin['name']).to_s }.reject { |name| name.end_with?('@builtin') }
    servers = Array(start['mcp_servers']).map { |server| server['name'].to_s }
    managed = ->(file, key) { MANAGED.flat_map { |dir| (JSON.parse(File.read(File.join(dir, file)))[key] || {}).keys rescue [] } }
    (plugins - managed['managed-settings.json', 'enabledPlugins']).map { |name| "plugin #{name}" } +
      (servers - managed['managed-mcp.json', 'mcpServers']).map { |name| "MCP server #{name}" }
  end

  # What Claude Code says when the session starts; nil when it says nothing.
  def run(dir, command)
    nowhere = 'http://127.0.0.1:9'
    env = %w[ANTHROPIC_BASE_URL ANTHROPIC_BEDROCK_BASE_URL ANTHROPIC_VERTEX_BASE_URL ANTHROPIC_FOUNDRY_BASE_URL].to_h { |name| [name, nowhere] }
    env.update('CLAUDE_CODE_MAX_RETRIES' => '0', 'CLAUDE_CODE_DISABLE_AUTO_MEMORY' => '1')
    Tempfile.create('bf-start-') do |out|
      pid = Process.spawn(env, *command, chdir: dir, in: File::NULL, out: out.path, err: File::NULL, pgroup: true)
      begin
        Timeout.timeout(PROBE_SECONDS) { Process.wait(pid) }
      rescue Timeout::Error
        Process.kill('KILL', -pid)
        Process.wait(pid)
      end
      File.foreach(out.path).map { |line| JSON.parse(line) rescue nil }
          .find { |event| event.is_a?(Hash) && event['type'] == 'system' && event['subtype'] == 'init' }
    end
  rescue SystemCallError
    nil
  end

  def settings
    file = [@settings, @legacy].find { |path| File.exist?(path) } or return {}
    value = JSON.parse(File.read(file))
    raise "#{file} is not a JSON object" unless value.is_a?(Hash)
    value
  rescue JSON::ParserError
    raise "#{file} is not valid JSON"
  end

  def excluded(value)
    list = value['claudeMdExcludes'] || []
    raise "claudeMdExcludes in #{@settings} is not a list" unless list.is_a?(Array)
    list
  end

  # Claude Code matches these as globs, in which a backslash does not quote:
  # any character that could mean something becomes the one-character wildcard.
  def patterns(dir)
    glob = dir.gsub(/[^[:alnum:] _.,=~\/-]/, '?')
    FILES.map { |name| "#{glob}/#{name}" } << "#{glob}/#{RULES}/**"
  end

  def present(dir)
    FILES.map { |name| File.join(dir, name) }.select { |file| File.file?(file) } +
      Dir.glob('**/*.md', base: File.join(dir, RULES)).sort.map { |name| File.join(dir, RULES, name) }
  end

  def match?(pattern, file)
    flags = File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB
    pattern == file || File.fnmatch?(pattern, file, flags) ||
      (pattern.end_with?('/**') && File.fnmatch?("#{pattern}/*", file, flags))
  end

  # The repository's root: a rig may be a directory inside a repository.
  def top(dir)
    out, status = Open3.capture2('git', '-C', dir, 'rev-parse', '--show-toplevel', err: File::NULL)
    physical(status.success? ? out.chomp : dir)
  end

  # Without the filesystem root, which Claude Code skips.
  def ancestors(dir)
    list = []
    until dir == '/'
      list << dir
      dir = File.dirname(dir)
    end
    list
  end

  def physical(path)
    File.exist?(path) || path == '/' ? File.realpath(path) : File.join(physical(File.dirname(path)), File.basename(path))
  end
end

begin
  verb, city, *rest = ARGV
  isolation = AgentIsolation.new(city)
  case verb
  when 'write', 'leaks'
    isolation.read_roots($stdin.each_line)
    isolation.public_send(verb)
  when 'probe' then isolation.probe(rest.shift, rest)
  else raise "unknown command: #{verb}"
  end
rescue StandardError => e
  warn "bulletfarm: #{e.message}"
  exit 1
end
