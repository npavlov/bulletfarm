. "$(dirname "$0")/../helpers.sh"
t_scratch
t_status "each live preview gets a different port and private disposable data" 0 ruby --disable-gems -I "$T_ROOT/lib" - "$T_SCRATCH" <<'RUBY'
require 'env-isolation'
root = ARGV.fetch(0)
paths = []
ports = File.join(root, 'ports')
PreviewIsolation.with_instance(root, ports, 'alpha', 'http://127.0.0.1:{port}/a') do |a|
  paths << a.fetch('BF_ENV_DATA')
  File.write(File.join(paths[0], 'marker'), 'alpha')
  PreviewIsolation.with_instance(root, ports, 'beta', 'http://127.0.0.1:{port}/b') do |b|
    paths << b.fetch('BF_ENV_DATA')
    abort 'shared data' if File.exist?(File.join(paths[1], 'marker'))
    abort 'shared port' if a['BF_ENV_PORT'] == b['BF_ENV_PORT']
    abort 'unexpected URL' unless b['BF_ENV_URL'] == "http://127.0.0.1:#{b['BF_ENV_PORT']}/b"
    paths.each { |p| abort 'public data directory' unless (File.stat(p).mode & 0777) == 0700 }
  end
  abort 'active data lost' unless File.exist?(paths[0])
  abort 'stopped data retained' if File.exist?(paths[1])
end
abort 'data retained after stop' if paths.any? { |p| File.exist?(p) }
RUBY
t_done
