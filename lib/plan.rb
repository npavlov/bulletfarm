require 'digest'
require 'json'
require 'open3'
require 'set'
require_relative 'path-glob'

class PlanFields < Hash
  def []=(key, value)
    raise ArgumentError, "duplicate JSON field #{key}" if key?(key)
    super
  end
end

def fields(object, expected, label)
  raise ArgumentError, "#{label} must have exactly #{expected.join(', ')}" unless
    object.is_a?(Hash) && object.keys.sort == expected.sort
end

def text?(value)
  value.is_a?(String) && !value.strip.empty? && !value.include?("\0")
end

def strings(value, label, allow_empty: false)
  raise ArgumentError, "#{label} must be a list of distinct nonempty strings" unless
    value.is_a?(Array) && (allow_empty || !value.empty?) && value.all? { |v| text?(v) } && value.uniq == value
end

def read_plan(bytes)
  lines = bytes.lines.map(&:chomp)
  fences = lines.each_index.select { |i| lines[i] == '```bulletfarm-plan' }
  raise ArgumentError, 'expected exactly one bulletfarm-plan fence' unless fences.length == 1
  opening = fences.first
  raise ArgumentError, 'technical design must precede the work plan' if lines.take(opening).join.strip.empty?
  ending = lines.rindex { |l| !l.strip.empty? }
  raise ArgumentError, 'work plan must end design.md with a closing fence' unless ending > opening && lines[ending] == '```'
  JSON.parse(lines[(opening + 1)...ending].join("\n"), object_class: PlanFields)
end

def validate(plan, policy)
  specialists = policy == 'specialists'
  expected = specialists ? 2 : 1
  keys = %w[schema token_budget not_needed units]
  fields(plan, specialists ? keys : keys + ['crew'], 'plan')
  raise ArgumentError, "expected schema = #{expected}" unless plan['schema'].is_a?(Integer) && plan['schema'] == expected
  if specialists
    raise ArgumentError, 'plan needs at least one unit' unless plan['units'].is_a?(Array) && !plan['units'].empty?
  else
    cap = Integer(policy, 10)
    crew = plan['crew']
    raise ArgumentError, "crew must be an integer between 1 and #{cap}" unless crew.is_a?(Integer) && crew.between?(1, cap)
    raise ArgumentError, 'crew must match the number of units' unless plan['units'].is_a?(Array) && plan['units'].length == crew
  end
  raise ArgumentError, 'token_budget must be a positive integer' unless plan['token_budget'].is_a?(Integer) && plan['token_budget'].positive?
  excluded = plan['not_needed']
  raise ArgumentError, 'not_needed must be an array' unless excluded.is_a?(Array)
  excluded.each do |entry|
    fields(entry, %w[work reason], 'not_needed entry')
    raise ArgumentError, 'not_needed needs both work and a reason' unless entry.values.all? { |v| text?(v) }
  end
  units = plan['units']

  needs = {}
  units.each do |u|
    keys = %w[id title surface acceptance needs]
    if specialists
      keys += %w[role tester]
      keys << 'security_acceptance' if u.is_a?(Hash) && (u['role'] == 'security' || u.key?('security_acceptance'))
    end
    fields(u, specialists ? keys : keys, 'unit')
    if specialists
      raise ArgumentError, "unit role must be backend, frontend, fullstack or security" unless %w[backend frontend fullstack security].include?(u['role'])
      raise ArgumentError, 'unit tester must be a boolean' unless [true, false].include?(u['tester'])
      raise ArgumentError, 'security_acceptance requires the security role' if u['role'] != 'security' && u.key?('security_acceptance')
      strings(u['security_acceptance'], "#{u['id']}.security_acceptance") if u['role'] == 'security'
    end
    id = u['id']
    raise ArgumentError, "bad unit id #{id.inspect}" unless id.is_a?(String) && id.match?(/\A[a-z0-9][a-z0-9-]*\z/)
    raise ArgumentError, "duplicate unit id #{id}" if needs.key?(id)
    raise ArgumentError, "#{id}: title is empty" unless text?(u['title'])
    strings(u['acceptance'], "#{id}.acceptance")
    strings(u['surface'], "#{id}.surface")
    strings(u['needs'], "#{id}.needs", allow_empty: true)
    needs[id] = u['needs']
  end
  needs.each do |id, deps|
    missing = deps - needs.keys
    raise ArgumentError, "#{id}: unknown prerequisite #{missing.join(', ')}" unless missing.empty?
  end
  until needs.empty?
    ready = needs.select { |_, deps| deps.empty? }.keys
    raise ArgumentError, "cyclic prerequisites among #{needs.keys.join(', ')}" if ready.empty?
    ready.each { |id| needs.delete(id) }
    needs.transform_values! { |deps| deps - ready }
  end
end

def glob?(path)
  path.match?(/[*?\[]/)
end

def owned_files(units, root, profile)
  listing, status = Open3.capture2('git', '-C', root, 'ls-files', '-z')
  raise 'cannot read tracked paths from the worktree' unless status.success?
  candidates = listing.split("\0").to_set
  units.each do |unit|
    unit['surface'].each do |p|
      raise ArgumentError, "invalid writable path #{p.inspect}" if
        p.start_with?('/') || p.end_with?('/') || (p.split('/') & ['', '.', '..', '.git']).any?
      next if glob?(p)
      raise ArgumentError, "name files or a glob for the directory #{p}" if File.directory?(File.join(root, p))
      # A missing literal is a planned addition. Never assign children of a
      # symlink: their writes need not stay inside this physical checkout.
      parent = root
      p.split('/')[0...-1].each do |part|
        parent = File.join(parent, part)
        raise ArgumentError, "path traverses a symlink: #{p}" if File.symlink?(parent)
        raise ArgumentError, "path traverses a file: #{p}" if File.exist?(parent) && !File.directory?(parent)
      end
      candidates << p
    end
  end
  candidates.each do |path|
    parent = File.dirname(path)
    until parent == '.'
      raise ArgumentError, "path traverses a planned file: #{path}" if candidates.include?(parent)
      parent = File.dirname(parent)
    end
  end
  owners = {}
  areas = profile.fetch('surfaces').values.flatten
  units.each_with_object({}) do |unit, result|
    id = unit['id']
    files = Set.new
    unit['surface'].each do |pattern|
      matched = glob?(pattern) ? candidates.select { |p| bf_path_matches?(pattern, p) } : [pattern]
      raise ArgumentError, "#{id}: no files match #{pattern}; list planned additions literally" if matched.empty?
      files.merge(matched)
    end
    result[id] = files.sort
    files.each do |path|
      raise ArgumentError, "#{id}: #{path} is outside all project surfaces" unless areas.any? { |g| bf_path_matches?(g, path) }
      raise ArgumentError, "overlapping file #{path} in #{owners[path]} and #{id}" if owners.key?(path)
      owners[path] = id
    end
  end
end

begin
  mode, tree, folder, policy, candidate = ARGV
  root = File.realpath(tree)
  spec = File.realpath(File.expand_path(folder, root))
  raise ArgumentError, 'spec folder is outside the worktree' unless spec == root || spec.start_with?(root + '/')
  raise ArgumentError, 'expected specialists or a recorded legacy cap' unless policy == 'specialists' || policy.match?(/\A[1-9][0-9]*\z/)
  path = File.join(spec, 'design.md')
  raise ArgumentError, 'design.md must be a regular file in the spec folder' if File.symlink?(path) || !File.file?(path)
  # A proposed replacement for design.md, checked before it is written.
  if candidate
    raise ArgumentError, 'the proposed design must be a regular file' if File.symlink?(candidate) || !File.file?(candidate)
    path = candidate
  end
  bytes = File.read(path)
  plan = read_plan(bytes)
  validate(plan, policy)
  if mode == 'accepted'
    puts JSON.generate(plan)
    exit 0
  end
  ownership = owned_files(plan['units'], root, JSON.parse(STDIN.read))
  result = case mode
           when 'json' then plan
           when 'files' then ownership
           when 'inspect'
             {'sha256' => Digest::SHA256.hexdigest(bytes), 'plan' => plan, 'files' => ownership}
           end
  puts JSON.generate(result)
rescue ArgumentError, SystemCallError, RuntimeError, JSON::ParserError => e
  warn "plan: #{e.message}"
  exit 1
end
