. "$(dirname "$0")/../helpers.sh"
t_scratch
"$T_ROOT/bin/bulletfarm" --help --json > "$T_SCRATCH/verbs.json" || exit 1
t_status 'each operator action maps to a discovered CLI verb and documented arguments' 0 ruby --disable-gems -ryaml -rjson - "$T_ROOT" "$T_SCRATCH/verbs.json" <<'RUBY'
root, listing = ARGV
verbs = JSON.parse(File.read(listing)).fetch('verbs').map { |row| row.fetch('name') }
contract = YAML.safe_load(File.read(File.join(root, 'control-center/api/openapi.yaml')))
operations = contract.fetch('paths').values.flat_map do |path|
  path.values.select { |operation| operation.is_a?(Hash) }.map { |operation| operation['operationId'] }.compact
end
# The device exchanges its own invitation. EventSource subscribes for a client.
actions = operations - %w[exchangePairing streamEvents]
table = File.read(File.join(root, 'docs/operator-actions.md')).scan(/^\| `(\w+)` \| ([^|]+) \|$/)
ids = table.map(&:first)
abort "Missing CLI actions: #{(actions - ids).join(', ')}" unless (actions - ids).empty?
abort "Unknown API operations: #{(ids - actions).join(', ')}" unless (ids - actions).empty?
abort 'Duplicate operator actions in table' unless ids.uniq == ids
table.each do |operation, cell|
  forms = cell.scan(/`([^`]+)`/).flatten
  abort "No command for #{operation}" if forms.empty?
  forms.each do |form|
    verb, *args = form.split
    abort "Missing CLI verb #{verb} for #{operation}" unless verbs.include?(verb)
    help = File.read(File.join(root, 'commands', verb, 'help.md'))
    tokens = help.scan(/--[a-z][a-z0-9-]*|[a-zA-Z][a-zA-Z0-9_-]*/)
    args.reject { |arg| arg == arg.upcase }.each do |token|
      abort "Missing CLI argument #{token} in #{verb} help for #{operation}" unless tokens.include?(token)
    end
  end
end
RUBY
t_done
