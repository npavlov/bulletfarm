# Text a gate writes to the forge names no place on this machine: a pull
# request can be public, and an absolute path tells the operator's user name
# and how their disk is laid out. Local records keep the real text; only what
# leaves goes through here (docs/forge.md, "Local paths").
#
#   ruby local-paths.rb text   < DESCRIPTION
#   ruby local-paths.rb review < REVIEW_FILE     the bodies of a review file
#
# LocalPaths.find names them instead, for a warning (lib/profile-paths.rb).
#
# The places come from the environment and the city's own files: every rig
# bound to it and where their worktrees go. A path is found wherever it
# stands in the text: quoted, shell-escaped, after `--flag=` or in a URL.
require 'etc'
require 'json'
require 'open3'

module LocalPaths
  HOME = '~'.freeze
  CITY = '{city}'.freeze
  RIG = '{repository}'.freeze
  TREE = '{worktree}'.freeze
  TREES = '{worktrees}'.freeze
  TMP = '{tmp}'.freeze

  CITY_VARS = %w[BULLETFARM_CITY_DIR GC_CITY_PATH GC_CITY].freeze
  RIG_VARS = %w[BF_RIG_DIR BULLETFARM_RIG_DIR GC_RIG_ROOT].freeze
  BASE_VARS = %w[BF_WORKTREE_BASE BULLETFARM_WORKTREE_BASE].freeze
  SLASH = '(?:\\\\*/)+'.freeze
  # A longer name is another directory; a dot that ends a sentence is not one.
  STOP = '(?![\p{Alnum}_-]|\.[\p{Alnum}_])'.freeze
  PRIVATE = "(?:#{SLASH}private)?".freeze
  # macOS gives every user a temporary directory of their own.
  USER_TMP = /#{PRIVATE}#{SLASH}var#{SLASH}folders#{SLASH}[\w+-]+#{SLASH}[\w+-]+(?:#{SLASH}[TC0]#{STOP})?/.freeze
  SHARED_TMP = %r{(?<![\p{Alnum}_.~\})-])#{PRIVATE}#{SLASH}(?:var#{SLASH})?tmp(?=\\*/[^\s/])}.freeze

  module_function

  # shared_tmp: also hide what lies in /tmp. A review quotes the project's own
  # code, where /tmp/x is part of the finding, so it stays there.
  def hide(text, city: nil, rig: nil, base: nil, shared_tmp: true)
    text = text.dup.force_encoding(Encoding::UTF_8).scrub
    places(city, rig, base).each { |pattern, name| text = text.gsub(pattern) { name } }
    text = text.gsub(USER_TMP) { TMP }
    shared_tmp ? text.gsub(SHARED_TMP) { TMP } : text
  end

  # The rest of a path in a shell command, after the place it starts with.
  REST = %q((?:\\\\.|[^\s'"`;|&()<>:,\\\\])*).freeze

  # The paths of this machine that TEXT names, each as it stands there. What
  # lies in the shared /tmp is not one: every machine has that directory.
  def find(text, city: nil, rig: nil, base: nil)
    text = text.dup.force_encoding(Encoding::UTF_8).scrub
    found = []
    (places(city, rig, base).map(&:first) + [USER_TMP]).each do |place|
      text = text.gsub(/(?:#{place.source})#{REST}/) do |path|
        found << path
        ' ' # A shorter place does not find it again.
      end
    end
    found.uniq
  end

  # The longest path first: a worktree lies in the city and the city in the home.
  def places(city, rig, base)
    home = [ENV['HOME'], account&.dir].compact
    cities = [city, *ENV.values_at(*CITY_VARS), *home.select { |dir| File.file?(File.join(dir, 'city.toml')) }]
    cities = cities.select { |dir| usable?(dir) }.uniq
    found = []
    add = ->(name, dirs) { dirs.each { |dir| found << [dir, name] } }
    add.call(TREES, [base, *ENV.values_at(*BASE_VARS), *cities.flat_map { |dir| worktree_bases(dir) }])
    add.call(CITY, cities)
    add.call(RIG, [rig, *ENV.values_at(*RIG_VARS), *cities.flat_map { |dir| rigs(dir) }])
    add.call(HOME, home)
    add.call(TMP, [ENV['TMPDIR']].reject { |dir| dir.to_s.match?(%r{\A(?:/private)?(?:/var)?/tmp/?\z}) })
    found = found.select { |dir, _| usable?(dir) }.flat_map { |dir, name| spellings(dir).map { |path| [path, name] } }
    found = found.uniq(&:first).each_with_index.sort_by { |(path, _), i| [-path.size, i] }.map(&:first)
    found.flat_map do |path, name|
      root = pattern(path)
      own = name == TREES ? [[/#{root}#{SLASH}[a-z0-9][a-z0-9-]*#{SLASH}(?:run|units#{SLASH}[a-z0-9][a-z0-9-]*)#{STOP}/, TREE]] : []
      own + [[/#{root}#{STOP}/, name]]
    end + user_forms(home)
  end

  # A harness names its scratch directories after a path with its slashes
  # turned into dashes, and a shell accepts ~name.
  def user_forms(home)
    dashed = home.select { |dir| usable?(dir) && dir.count('/') > 1 }.uniq.map do |dir|
      [/#{Regexp.escape(dir.chomp('/').gsub(/[^A-Za-z0-9]/, '-'))}(?![\p{Alnum}_])/, HOME]
    end
    name = account&.name.to_s
    name.empty? ? dashed : dashed + [[/(?<![\p{Alnum}_~.\/-])~#{Regexp.escape(name)}#{STOP}/, HOME]]
  end

  def account
    Etc.getpwuid
  rescue ArgumentError
    nil
  end

  def usable?(dir)
    dir.to_s.match?(%r{\A/+[^/]})
  end

  def spellings(dir)
    real = begin
      File.realpath(dir)
    rescue SystemCallError
      dir
    end
    [dir, real].map { |path| path.squeeze('/').chomp('/').sub(%r{\A/private(?=/(?:tmp|var)/)}, '') }.uniq
  end

  # One path component alone (/root, /work) is matched only where a path
  # starts: it is also an ordinary part of longer ones.
  def pattern(path)
    parts = path.split('/').drop(1)
    text = parts.map { |part| SLASH + part.gsub(/./) { |c| c.match?(/[\p{Alnum}_-]/) ? c : "\\\\*#{Regexp.escape(c)}" } }.join
    text = PRIVATE + text if %w[tmp var].include?(parts.first)
    parts.size == 1 ? "(?<![\\p{Alnum}_.~})-])#{text}" : text
  end

  def rigs(city)
    bound = false
    File.readlines(File.join(city, '.gc/site.toml'), encoding: 'UTF-8').map do |line|
      bound = line.match?(/\A\s*\[\[rig\]\]/) if line.match?(/\A\s*\[/)
      line[/\A\s*path\s*=\s*(["'])(.*)\1/, 2] if bound
    end.compact
  rescue SystemCallError
    []
  end

  def worktree_bases(city)
    out, = Open3.capture2('git', 'config', '--null', '--file', File.join(city, '.gc/bulletfarm.conf'),
                          '--get-regexp', '^rig\..*\.worktreebase$', err: File::NULL)
    names = Dir.children(File.join(city, 'worktrees')).map { |name| File.join(city, 'worktrees', name) } if
      File.directory?(File.join(city, 'worktrees'))
    out.split("\0").map { |entry| entry.split("\n", 2).last } + (names || [])
  end

  def review(document)
    text = ->(body) { hide(body.is_a?(String) ? body : JSON.generate(body), shared_tmp: false) }
    comments = document['comments']&.map { |c| c.is_a?(Hash) && c['body'] ? c.merge('body' => text.call(c['body'])) : c }
    summary = document['summary']
    summary = summary.is_a?(Hash) ? summary.merge('body' => text.call(summary['body'].to_s)) : summary && text.call(summary)
    document.merge({'comments' => comments, 'summary' => summary}.compact)
  end
end

if $PROGRAM_NAME == __FILE__
  input = STDIN.binmode.read.force_encoding(Encoding::UTF_8)
  case ARGV.first
  when 'text' then STDOUT.binmode.write(LocalPaths.hide(input))
  when 'review' then puts JSON.generate(LocalPaths.review(JSON.parse(input)))
  else abort 'usage: local-paths.rb text|review'
  end
end
