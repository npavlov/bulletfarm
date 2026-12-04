# frozen_string_literal: true

require 'json'
require 'yaml'
require 'set'
require 'digest'
require 'open3'
require 'strscan'

# All file reads pass through the Git index and the resolved worktree boundary.
class RuleTree
  attr_reader :paths, :root
  attr_accessor :excludes

  def initialize(directory)
    @root = File.realpath(directory)
    prefix, status = Open3.capture2('git', '-C', @root, 'rev-parse', '--show-prefix')
    raise ArgumentError, 'expected a Git worktree root' unless status.success? && prefix == "\n"

    list, status = Open3.capture2('git', '-C', @root, 'ls-files', '--stage', '-z')
    raise ArgumentError, 'could not list tracked files' unless status.success?

    @paths = Set.new
    list.split("\0").each do |entry|
      header, path = entry.split("\t", 2)
      @paths.add(path) if header.match?(/\A(?:100644|100755|120000) \h+ 0\z/)
    end
    @excludes = []
  end

  def ignored?(path)
    return true if %w[CLAUDE.local.md AGENTS.local.md].include?(File.basename(path))
    return true if path.match?(%r{(?:\A|/)(?:\.agents|\.codex|\.gemini)/})
    parts = path.split('/')
    if (index = parts.index('.claude'))
      suffix = parts[(index + 1)..-1].join('/')
      return true unless suffix.match?(%r{\A(?:CLAUDE\.md|AGENTS\.md|rules/.+\.md)\z})
    end
    @excludes.any? do |glob|
      File.fnmatch?(glob, File.join(@root, path), File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB)
    end
  end

  def resolve(path, config: false)
    return unless @paths.include?(path)
    full = File.realpath(File.join(@root, path))
    return unless full.start_with?(@root + '/') && File.file?(full)
    real = full.delete_prefix(@root + '/')
    return unless @paths.include?(real)
    # A settings file may live inside a reserved directory. Only the named
    # settings file gets this exception; a symlink cannot import private rules.
    unless config && path == real
      return if ignored?(path) || ignored?(real)
    end
    real
  rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP
    nil
  end

  def read(real)
    data = File.binread(File.join(@root, real)).force_encoding('UTF-8')
    raise ArgumentError, "#{real}: expected UTF-8 text" unless data.valid_encoding? && !data.include?("\0")
    data.gsub("\r\n", "\n")
  end

  def settings(path, parser)
    real = resolve(path, config: true)
    return {} unless real
    settings = parser.call(read(real)) || {}
    raise ArgumentError, "#{path}: expected a settings mapping" unless settings.is_a?(Hash)
    settings
  end
end

# The only Codex setting needed here is a top-level TOML string array. Accept
# basic/literal strings, multi-line arrays, comments and a trailing comma.
def codex_settings(text)
  scan = StringScanner.new(text)
  skip = /(?:[ \t\r\n]+|\#[^\n]*)*/
  loop do
    scan.skip(skip)
    return {} if scan.eos? || scan.peek(1) == '[' # Named tables end the root mapping.
    break if scan.scan(/(?:project_doc_fallback_filenames|"project_doc_fallback_filenames"|'project_doc_fallback_filenames')[ \t]*=/)

    # Skip one unrelated assignment, including quoted text, multi-line arrays
    # and inline tables, so their contents cannot masquerade as a root key.
    depth = 0
    until scan.eos?
      if scan.scan(/"""(?:\\.|(?!""").)*"""/m) || scan.scan(/'''.*?'''/m) ||
         scan.scan(/"(?:\\.|[^"\\])*"|'[^']*'|\#[^\n]*/)
        next
      end
      char = scan.getch
      depth += 1 if ['[', '{'].include?(char)
      depth -= 1 if [']', '}'].include?(char)
      break if char == "\n" && depth <= 0
    end
  end
  scan.skip(skip)
  raise ArgumentError, 'expected Codex fallback filenames array' unless scan.scan(/\[/)
  names = []
  loop do
    scan.skip(skip)
    break if scan.scan(/\]/)
    if (quoted = scan.scan(/"(?:\\.|[^"\\\n])*"/))
      names << JSON.parse(quoted)
    elsif (literal = scan.scan(/'[^'\n]*'/))
      names << literal[1...-1]
    else
      raise ArgumentError, 'expected a quoted Codex fallback filename'
    end
    scan.skip(skip)
    break if scan.scan(/\]/)
    raise ArgumentError, 'expected comma between Codex fallback filenames' unless scan.scan(/,/)
  end
  { 'names' => names }
end

# Holds only candidate metadata. Imports and text are read in precedence order
# so duplicates and the attribution of imports are deterministic.
Candidate = Struct.new(:source, :family, :base, :rank, :kind)

class RuleDiscovery
  def initialize(tree)
    @tree = tree
    settings = tree.settings('.claude/settings.json', JSON.method(:parse))
    tree.excludes = Array(settings['claudeMdExcludes']).grep(String)
    gemini = tree.settings('.gemini/settings.json', JSON.method(:parse))
    @gemini = ['GEMINI.md'] + Array(gemini.dig('context', 'fileName'))
    @fallbacks = tree.settings('.codex/config.toml', method(:codex_settings)).fetch('names', [])
    @aider = Array(tree.settings('.aider.conf.yml', YAML.method(:safe_load))['read']).map { |p| p.to_s.sub(%r{\A\./}, '') }
    @agents = {}
  end

  def agents_file(base)
    @agents.fetch(base) do
      names = %w[AGENTS.override.md AGENTS.md] + @fallbacks
      @agents[base] = names.find do |name|
        next unless name.is_a?(String) && File.basename(name) == name
        path = base.empty? ? name : "#{base}/#{name}"
        real = @tree.resolve(path)
        real && !@tree.read(real).strip.empty?
      end
    end
  end

  def candidates
    paths = @tree.paths.to_a.sort
    contributing = %w[.github . docs].lazy.map do |dir|
      paths.find do |p|
        File.dirname(p) == dir && File.basename(p).match?(/\Acontributing(?:\..*)?\z/i) && @tree.resolve(p)
      end
    end.find(&:itself)
    paths.map { |p| classify(p, contributing) }.compact
  end

  def classify(path, contributing)
    base = File.dirname(path)
    base = '' if base == '.'
    name = File.basename(path)
    # The catalogue numbers establish precedence inside the single-file and
    # rule-directory groups respectively.
    rule = lambda do |family, rank, scope = '', kind = :single|
      Candidate.new(path, family, scope.to_s, rank, kind)
    end
    return rule.call('contributing', 1) if path == contributing
    case path
    when '.junie/AGENTS.md', '.junie/guidelines.md', %r{\A\.junie/guidelines/.*\.md\z}
      return rule.call('junie', 17)
    when '.junie/playbook.md', %r{\A\.junie/rules/[^/]+\.md\z}
      return rule.call('junie', 17) unless @tree.resolve('.junie/AGENTS.md')
    when %r{\A(?:(.+)/)?\.claude/(?:CLAUDE|AGENTS)\.md\z}
      return rule.call('claude', 4, Regexp.last_match(1))
    when %r{\A(?:(.+)/)?\.claude/rules/.*\.md\z}
      return rule.call('claude', 6, Regexp.last_match(1), :directory)
    when '.github/copilot-instructions.md'
      return rule.call('copilot', 7)
    when %r{\A\.github/instructions/.*\.instructions\.md\z}
      return rule.call('copilot', 8, '', :directory)
    when 'REVIEW.md'
      return rule.call('copilot', 9)
    when '.cursorrules'
      return rule.call('cursor', 10)
    when %r{\A\.cursor/rules/.*\.mdc?\z}
      return rule.call('cursor', 11, '', :directory)
    when %r{\A(?:(.+)/)?\.(devin|windsurf)/global_rules\.md\z}
      dir = Regexp.last_match(1)
      devin = [dir, '.devin/global_rules.md'].compact.join('/')
      return rule.call('windsurf', 13, dir) if path == devin || !@tree.resolve(devin)
    when %r{\A(?:(.+)/)?\.(?:devin|windsurf)/rules/[^/]+\.md\z}
      return rule.call('windsurf', 14, Regexp.last_match(1), :directory)
    when '.clinerules', %r{\A(?:\.clinerules|\.cline/rules)/.*\.md\z}
      return rule.call('cline', 15, '', :directory)
    when '.rules'
      return rule.call('zed', 16)
    when %r{\A\.kiro/steering/[^/]+\.md\z}
      return rule.call('kiro', 18, '', :directory)
    when %r{\A(?:(.+)/)?\.grok/rules/[^/]+\.md\z}
      return rule.call('grok', 19, Regexp.last_match(1), :directory)
    end
    return if @tree.ignored?(path)
    if %w[AGENTS.md AGENTS.override.md].include?(name)
      return rule.call('agents-md', 2, base) if name == agents_file(base)
      return
    end
    return rule.call('agents-md', 2, base) if %w[AGENT.md Agents.md].include?(name)
    return rule.call('codex', 3, base) if @fallbacks.include?(name) && name == agents_file(base)
    return rule.call('claude', 4, base) if %w[CLAUDE.md Claude.md].include?(name)
    return rule.call('gemini', 5, base) if @gemini.include?(name)
    return rule.call('windsurf', 12, base) if name == '.windsurfrules'
    return rule.call('aider', 20) if @aider.include?(path)
    nil
  end
end

def frontmatter(raw, family)
  header = /\A---[ \t]*\n(.*?)^---[ \t]*(?:\n|\z)/m.match(raw)
  return [{}, raw] unless header
  body = raw[header.end(0)..-1]
  yaml = header[1]
  if family == 'cursor'
    # Cursor writes unquoted globs starting with '*' (a YAML alias marker).
    yaml = yaml.gsub(/^(globs\s*:\s*)(\*[^\n]*)$/) { "#{Regexp.last_match(1)}#{Regexp.last_match(2).to_json}" }
  end
  fields = YAML.safe_load(yaml)
  [fields.is_a?(Hash) ? fields : {}, body]
rescue Psych::Exception
  [{}, family == 'cline' ? raw : body]
end

def glob_list(value)
  return [] if value.nil?
  return value.grep(String).map(&:strip).reject(&:empty?) if value.is_a?(Array)
  # Commas in brace alternations and character classes belong to the glob.
  value.to_s.scan(/(?:\{[^}]*\}|\[[^\]]*\]|[^,])+/).map(&:strip).reject(&:empty?)
end

def expand_braces(pattern)
  pending = [pattern]
  expanded = []
  until pending.empty?
    item = pending.pop
    match = /\{([^{}]*,[^{}]*)\}/.match(item)
    unless match
      expanded << item
      next
    end
    options = match[1].split(',', -1)
    return [pattern] if pending.size + expanded.size + options.size > 1000
    prefix = match.pre_match
    suffix = match.post_match
    bytes = options.size * (prefix.bytesize + suffix.bytesize) + options.sum(&:bytesize)
    return [pattern] if bytes + expanded.sum(&:bytesize) + pending.sum(&:bytesize) > 4 * 1024 * 1024
    options.reverse_each { |opt| pending << prefix + opt + suffix }
  end
  expanded
end

# Intersect a root-anchored glob with the base directory for a nested rule.
# Each state is the remaining pattern after consuming the next directory name.
def within_base(pattern, base)
  return [pattern] if base.empty?
  states = [pattern.split('/')]
  base.split('/').each do |dir|
    following = []
    states.each do |segments|
      rest = segments
      while rest.first == '**'
        following << rest
        rest = rest.drop(1)
      end
      if rest.first && File.fnmatch?(rest.first, dir, File::FNM_DOTMATCH)
        following << rest.drop(1)
      end
    end
    states = following.uniq
  end
  states.reject(&:empty?).map { |suffix| ([base] + suffix).join('/') }
end

def metadata(c, fields)
  audience = c.source == 'REVIEW.md' ? 'review' : 'all'
  activation = 'always'
  globs = []
  description = fields['description'].to_s.strip
  if c.kind == :directory
    case c.family
    when 'claude', 'cline'
      globs = glob_list(fields['paths'])
      return if c.family == 'cline' && fields.key?('paths') && globs.empty?
    when 'cursor'
      unless fields['alwaysApply'].to_s == 'true'
        globs = glob_list(fields['globs'])
        if globs.empty?
          activation = 'description' unless description.empty?
          return if description.empty? && (c.source.end_with?('.mdc') || fields.key?('alwaysApply'))
        end
      end
    when 'copilot'
      audience = { 'code-review' => 'implement', 'cloud-agent' => 'review' }.fetch(fields['excludeAgent'], 'all')
      globs = glob_list(fields['applyTo'])
      activation = 'description' if globs.empty?
    when 'windsurf'
      case fields['trigger']
      when 'glob'
        globs = glob_list(fields['globs'])
        return if globs.empty?
      when 'model_decision', 'agent' then activation = 'description'
      when nil, 'always_on' # Always applies.
      else return
      end
    when 'kiro'
      case fields['inclusion']
      when 'fileMatch'
        globs = glob_list(fields['fileMatchPattern'])
        return if globs.empty?
      when 'auto' then activation = 'description'
      when nil, 'always' # Always applies.
      else return
      end
    end
  end
  return if activation == 'description' && description.empty?
  scope = c.base.empty? ? 'always' : ["#{c.base}/**"]
  if !globs.empty? && !globs.include?('**')
    scope = globs.flat_map do |glob|
      expand_braces(glob).flat_map do |pattern|
        anchored = pattern.include?('/')
        pattern = pattern.sub(%r{\A(?:\./|/)}, '')
        if c.family == 'claude'
          pattern = "**/#{pattern}" unless anchored
          c.base.empty? ? pattern : "#{c.base}/#{pattern}"
        else
          within_base(pattern, c.base)
        end
      end
    end.uniq
    return if scope.empty?
  end
  activation = 'globs' if activation == 'always' && scope != 'always'
  scope = ['**'] if activation == 'description' && scope == 'always'
  rule = { source: c.source, harness: c.family, activation: activation, scope: scope, audience: audience }
  rule[:description] = description unless description.empty?
  rule
end

class RuleCollector
  def initialize(tree)
    @tree = tree
    @emitted = Set.new
    @texts = Set.new
  end

  def collect
    entries = []
    RuleDiscovery.new(@tree).candidates.each do |c|
      real = @tree.resolve(c.source)
      next unless real
      fields, body = frontmatter(@tree.read(real), c.family)
      rule = metadata(c, fields)
      next unless rule
      precedence = [c.base.split('/').size, c.base, c.kind == :directory ? 1 : 0, c.rank,
                    %w[always globs description].index(rule[:activation]), c.source]
      entries << [precedence, real, body, rule]
    end
    bundle = []
    entries.sort_by(&:first).each do |_, real, body, rule|
      indexed = rule[:activation] == 'description'
      # Text shared by distinct scopes or audiences must still reach both.
      context = [rule[:scope], rule[:audience], rule[:activation], indexed && rule[:source]]
      next unless @emitted.add?([context, real])
      imports = []
      text = indexed ? '' : expand(body, rule[:source], rule[:harness], context, imports, 0).strip
      next if text.empty? && !indexed
      digest = Digest::SHA256.hexdigest(text)
      next unless @texts.add?([context, digest])
      bundle << rule.merge(text: text, imports: imports, order: bundle.size, sha256: digest, bytes: text.bytesize)
    end
    bundle
  end

  # Protect Markdown code from import expansion. Fence closers must use the
  # same character and be at least as long as the opening fence.
  MARKUP = %r{
    (?<fence>^[ ]{0,3}(?<edge>`{3,}|~{3,})[^\n]*\n.*?(?:^[ ]{0,3}\k<edge>(?:`*|~*)[ \t]*(?=\n|\z)|\z))
    |(?<span>(?<ticks>`+)(?!`).*?(?<!`)\k<ticks>(?!`))
    |(?<comment>^[ \t]*<!--.*?(?:-->|\z))
    |(?<kiro>\#\[\[file:(?<ref>[^\]\n]+)\]\])
    |(?<!\S)@(?<path>(?:\\[ ]|[^\s`"'<>])+)
  }mx.freeze

  def expand(body, source, family, context, imports, depth)
    return body unless %w[agents-md claude gemini copilot kiro].include?(family)
    at_limit = { 'agents-md' => 4, 'claude' => 4, 'gemini' => 5, 'copilot' => Float::INFINITY }[family]
    at_limit = nil if family == 'copilot' && depth.zero? && source != '.github/copilot-instructions.md'
    body.gsub(MARKUP) do |token|
      m = Regexp.last_match
      if m[:comment] && %w[claude agents-md].include?(family)
        next ''
      elsif m[:kiro] && %w[kiro agents-md].include?(family) && depth.zero?
        ref = m[:ref]
        range = /:(\d+)-(\d+)\z/.match(ref)
        start, finish = range.captures.map(&:to_i) if range
        next token if range && (start.zero? || start > finish)
        ref = range.pre_match if range
        base = family == 'kiro' ? '' : File.dirname(source)
        suffix = ''
      elsif m[:path] && at_limit && depth < at_limit
        ref = m[:path].sub(/[.,;:)]+\z/, '')
        suffix = m[:path].delete_prefix(ref)
        ref = ref.gsub('\\ ', ' ')
        base = File.dirname(source)
        next token if ref.start_with?('~') || (family == 'copilot' && ref.start_with?('/'))
      else
        next token
      end
      next token if ref.start_with?('~')
      absolute = File.expand_path(ref, File.join(@tree.root, base))
      next token unless absolute.start_with?(@tree.root + '/')
      target = absolute.delete_prefix(@tree.root + '/')
      real = @tree.resolve(target)
      next token unless real
      identity = range ? [real, start, finish] : real
      next suffix unless @emitted.add?([context, identity])
      imports << target unless imports.include?(target)
      content = @tree.read(real)
      content = content.lines[(start - 1)..(finish - 1)].to_a.join if range
      _, content = frontmatter(content, family)
      expand(content, target, family, context, imports, depth + 1).strip + suffix
    end
  end
end

# Ruby's fnmatch treats a trailing ** like a single star. A final **/*
# expresses every descendant, including dotfiles, in the canonical dialect.
def rule_glob_matches?(glob, path)
  return true if glob == '**'
  glob = "#{glob}/*" if glob.end_with?('/**')
  File.fnmatch?(glob, path, File::FNM_PATHNAME | File::FNM_DOTMATCH)
end

def select_rules(bundle, tree, audience, surface)
  raise ArgumentError, 'expected implement or review audience' unless %w[implement review].include?(audience)
  paths = Set.new
  surface.each do |entry|
    entry = entry.delete_prefix('./')
    if entry.empty? || entry.start_with?('/') || entry.split('/').include?('..')
      raise ArgumentError, "expected a worktree-relative path or glob, got #{entry.inspect}"
    end
    if entry == '.'
      paths.merge(tree.paths)
    elsif tree.paths.include?(entry)
      paths.add(entry)
    elsif entry.match?(/[?*\[{]/)
      patterns = expand_braces(entry)
      paths.merge(tree.paths.select { |p| patterns.any? { |glob| rule_glob_matches?(glob, p) } })
    else
      # A named file may be new. A directory covers its tracked descendants.
      paths.add(entry)
      prefix = entry.delete_suffix('/') + '/'
      paths.merge(tree.paths.select { |p| p.start_with?(prefix) })
    end
  end
  bundle.select do |rule|
    next false unless ['all', audience].include?(rule[:audience])
    scope = rule[:scope]
    scope == 'always' || scope == ['**'] ||
      scope.any? { |glob| paths.any? { |p| rule_glob_matches?(glob, p) } }
  end
end

RULE_PROMPT_BYTES = 32 * 1024
RULE_TRUNCATION_WARNING = "Warning: the rig rules exceed the prompt limit. Use --select to list all applicable sources.\n"

def prompt_block(rule)
  scope = rule[:scope] == 'always' ? 'all paths' : JSON.generate(rule[:scope])
  content = if rule[:activation] == 'description'
              "Read this source when relevant: #{rule[:description]}"
            else
              rule[:text]
            end
  "Source #{rule[:source].to_json} (#{scope})\n#{content}\n"
end

def render_rules(bundle)
  return "No rig instructions apply.\n" if bundle.empty?
  blocks = bundle.map { |r| prompt_block(r) }
  return blocks.join("\n") if blocks.sum(&:bytesize) + blocks.size - 1 <= RULE_PROMPT_BYTES

  # Give higher precedence rules space first, then display accepted blocks
  # in the normal general-to-specific order. Each block stays intact.
  remaining = RULE_PROMPT_BYTES - RULE_TRUNCATION_WARNING.bytesize
  kept = []
  blocks.reverse_each do |block|
    next if block.bytesize + 1 > remaining
    remaining -= block.bytesize + 1
    kept << block
  end
  (kept.reverse << RULE_TRUNCATION_WARNING).join("\n")
end

begin
  mode = ARGV.shift
  tree = RuleTree.new(ARGV.fetch(0))
  bundle = RuleCollector.new(tree).collect
  bundle = select_rules(bundle, tree, ARGV.fetch(1), ARGV.drop(2)) unless mode == 'collect'
  print(mode == 'prompt' ? render_rules(bundle) : JSON.generate(bundle) + "\n")
rescue ArgumentError, IndexError, JSON::ParserError, Psych::Exception, SystemCallError => e
  warn "rules: #{e.message}"
  exit 1
end
