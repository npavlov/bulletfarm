# Reserve a preview's port for its entire lifetime. The socket selects a
# free loopback port; flock keeps concurrent starts in this city from selecting
# it during the gap between socket closure and the project's own bind.
require 'fileutils'
require 'socket'
require 'tmpdir'

module PreviewIsolation
  def self.with_instance(run_dir, ports_dir, run, template)
    FileUtils.mkdir_p(ports_dir, mode: 0700)
    Dir.mktmpdir('data-', run_dir) do |data|
      loop do
        socket = TCPServer.new('127.0.0.1', 0)
        begin
          port = socket.addr[1].to_s
          File.open(File.join(ports_dir, port), File::RDWR | File::CREAT, 0600) do |lease|
            next unless lease.flock(File::LOCK_EX | File::LOCK_NB)
            environment = {'BF_ENV_PORT' => port, 'BF_ENV_HOST' => '127.0.0.1',
                           'BF_ENV_DATA' => data, 'BF_ENV_RUN' => run,
                           'BF_ENV_URL' => template.sub('{port}', port)}
            socket.close
            return yield(environment)
          end
        ensure
          socket.close unless socket.closed?
        end
      end
    end
  end
end
