require_relative '../../lib/env-isolation'
require_relative '../../lib/produced-files'
require 'json'
require 'tempfile'

# One child supervises the profile commands and owns their process groups.
# A file lock identifies a live instance, so a stale PID cannot signal
# another process. Stop requests also work while readiness is pending.
class Preview
  # Seconds a project gets to install its dependencies, then to become healthy.
  INSTALL_LIMIT = 600
  START_LIMIT = 300
  # Seconds a start or stop request waits before it answers.
  ANSWER_LIMIT = 50

  def initialize(city, rig, run)
    @city, @rig, @run = city, rig, run
    root = File.join(city, '.gc', 'bulletfarm', 'environments')
    @boot_file = File.join(root, '.service-boot')
    @ports = File.join(root, '.ports')
    @dir = File.join(root, rig, run)
    @state = File.join(@dir, 'state.json')
    @stop = File.join(@dir, 'stop')
    @log = File.join(@dir, 'preview.log')
    @lease = File.join(@dir, 'live')
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def live?
    return false unless File.exist?(@lease)
    File.open(@lease, 'r') { |f| !f.flock(File::LOCK_EX | File::LOCK_NB) }
  end

  def save(state, message = '', url = '')
    File.write(@state + '.new', JSON.generate(state: state, message: message, url: url))
    File.rename(@state + '.new', @state)
  end

  def status
    current = File.exist?(@state) ? JSON.parse(File.read(@state)) : {'state' => 'stopped'}
    if %w[starting running stopping].include?(current['state']) && !live?
      current = {'state' => 'failed', 'message' => 'The preview supervisor exited.'}
    end
    tail = if File.exist?(@log)
             File.open(@log, 'rb') do |f|
               f.seek([0, f.size - 8192].max)
               f.read.force_encoding('UTF-8').scrub.lines.last(40).join
             end
           else
             ''
           end
    {'runId' => @run, 'state' => current['state'], 'message' => current['message'].to_s,
     'url' => current['url'].to_s, 'log' => tail}
  end

  def start(tree, profile)
    FileUtils.mkdir_p(@dir, mode: 0700)
    File.open(File.join(@dir, 'command.lock'), 'a', 0600) do |control|
      control.flock(File::LOCK_EX)
      unless live?
        raise 'run has finished or is being aborted' if over?
        lease = File.open(@lease, 'a', 0600)
        lease.flock(File::LOCK_EX)
        FileUtils.rm_f(@stop)
        File.write(@log, '')
        save('starting')
        begin
          pid = fork do
            control.close
            Process.setsid
            STDIN.reopen(File::NULL)
            STDOUT.reopen(@log, 'a')
            STDERR.reopen(STDOUT)
            STDERR.sync = STDOUT.sync = true
            supervise(tree, profile)
            lease.close
            exit! 0
          end
          Process.detach(pid)
        ensure
          lease.close
        end
      end
    end
    # A slow build goes on starting by itself; the caller asks for its status.
    wait_for(return_late: true) { |s| s['state'] != 'starting' }
  end

  def stop
    return status unless File.directory?(@dir)
    File.open(File.join(@dir, 'command.lock'), 'a', 0600) do |control|
      control.flock(File::LOCK_EX)
      return status unless live?
      File.write(@stop, '')
      wait_for { |_s| !live? }
    end
  end

  def wait_for(return_late: false)
    deadline = now + ANSWER_LIMIT
    loop do
      snapshot = status
      return snapshot if yield(snapshot) || (return_late && now >= deadline)
      raise 'timed out waiting for preview' if now >= deadline
      sleep 0.1
    end
  end

  def launch(command, tree, environment)
    Process.spawn(environment, '/bin/bash', '-c', command, chdir: tree, pgroup: true,
                  in: File::NULL, out: [@log, 'a'], err: [:child, :out])
  end

  def terminate(pid)
    return unless pid
    Process.kill('TERM', -pid)
    sleep 0.15
    begin
      Process.waitpid(pid, Process::WNOHANG)
    rescue Errno::ECHILD
      # Short checks may already have been reaped.
    end
    Process.kill('KILL', -pid)
  rescue Errno::ESRCH
    # The process group already exited.
  ensure
    begin
      Process.waitpid(pid) if pid
    rescue Errno::ECHILD
      # Already reaped a completed command.
    end
  end

  def wait_success(pid, timeout)
    deadline = now + timeout
    loop do
      _, result = Process.waitpid2(pid, Process::WNOHANG)
      return result.success? if result
      return false if now >= deadline
      sleep 0.05
    end
  ensure
    terminate(pid)
  end

  # Run the profile's install command to its end, or until a stop is requested.
  def install(command, tree, environment, stop_requested)
    pid = launch(command, tree, environment)
    deadline = now + INSTALL_LIMIT
    until stop_requested.call
      _, result = Process.waitpid2(pid, Process::WNOHANG)
      return if result&.success?
      raise "The profile install command failed (#{exit_words(result)})." if result
      raise "The profile install command did not finish within #{INSTALL_LIMIT / 60} minutes." if now >= deadline
      sleep 0.1
    end
  ensure
    terminate(pid)
  end

  def exit_words(result)
    "exit #{result.exitstatus || 128 + result.termsig}"
  end

  def check(command, tree, environment, timeout)
    wait_success(launch(command, tree, environment), timeout)
  end

  def service_boot
    File.read(@boot_file)
  rescue Errno::ENOENT
    nil # The city can use previews from the CLI before installing the service.
  end

  # Whether the run no longer has a local build. A finished feature keeps its
  # own until its worktree is cleaned up: its change is then waiting for
  # review, when a person most wants to look at it.
  def over?
    Tempfile.create('convoy', @dir) do |out|
      pid = Process.spawn(ENV.fetch('GC_BIN', 'gc'), '--city', @city, '--rig', @rig,
                          'bd', 'show', @run, '--json', pgroup: true, in: File::NULL,
                          out: out, err: File::NULL)
      return false unless wait_success(pid, 3)
      out.rewind
      bead = JSON.parse(out.read)
      bead = bead.first if bead.is_a?(Array)
      bead.is_a?(Hash) && bead['id'] == @run && bead['issue_type'] == 'convoy' &&
        (bead.dig('metadata', 'bf.abort_requested').to_s == 'true' || (bead['status'] == 'closed' && !published?(bead['metadata'] || {})))
    end
  rescue SystemCallError, JSON::ParserError
    false # An unavailable store is not evidence of closure.
  end

  def published?(meta)
    %w[full direct].include?(meta['bf.flow']) && meta['bf.phase'] == 'draft' && !meta['bf.pr_url'].to_s.empty?
  end

  def supervise(tree, profile)
    stopping = false
    %w[TERM INT HUP].each { |sig| Signal.trap(sig) { stopping = true } }
    boot = service_boot
    stop_requested = -> { stopping || File.exist?(@stop) || service_boot != boot }
    commands = profile.fetch('commands')
    config = profile.fetch('environment')
    error = ''
    PreviewIsolation.with_instance(@dir, @ports, @run, config.fetch('url')) do |env|
      begin
        address = env.fetch('BF_ENV_URL')
        if commands.key?('install')
          save('starting', 'Installing dependencies.', address)
          ProducedFiles.record(tree) { install(commands['install'], tree, env, stop_requested) }
        end
        unless stop_requested.call
          save('starting', 'Waiting for the build to become healthy.', address)
          pid = launch(commands.fetch('start'), tree, env)
        end
        deadline = now + START_LIMIT
        ended = nil
        until stop_requested.call
          break if check(config.fetch('health'), tree, env, 2)
          # A start command that ended well left its server in the background.
          ended ||= Process.waitpid2(pid, Process::WNOHANG)&.last
          raise "The profile start command failed (#{exit_words(ended)})." if ended && !ended.success?
          raise "The build did not pass its health check within #{START_LIMIT / 60} minutes." if now >= deadline
          sleep 0.25
        end
        unless stop_requested.call
          save('running', '', address)
          next_check = now + 5
          until stop_requested.call
            if now >= next_check
              break if over? || !File.directory?(tree)
              raise 'The running build failed its health check.' unless check(config.fetch('health'), tree, env, 5)
              next_check = now + 5
            end
            sleep 0.2
          end
        end
      rescue StandardError => e
        error = e.message
      ensure
        save('stopping')
        begin
          ok = check(commands.fetch('stop'), tree, env, 5) if pid && File.directory?(tree)
          error = 'The profile stop command failed.' if ok == false && error.empty?
        ensure
          terminate(pid)
        end
      end
    end
    save(error.empty? ? 'stopped' : 'failed', error)
  rescue StandardError => e
    save('failed', e.message)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    File.umask(0077)
    action, root, rig, run, tree, json = ARGV
    preview = Preview.new(root, rig, run)
    state = case action
            when 'start' then preview.start(tree, JSON.parse(STDIN.read))
            when 'stop' then preview.stop
            when 'status' then preview.status
            end
    if json == '1'
      puts JSON.generate(state)
    else
      puts [state['runId'], state['state'], state['url'], state['message']].reject(&:empty?).join('  ')
      puts state['log'] unless state['log'].empty?
    end
    if (action == 'start' && !%w[starting running].include?(state['state'])) || (action == 'stop' && state['state'] == 'failed')
      warn "env: #{state['message'].empty? ? state['state'] : state['message']}"
      exit 1
    end
  rescue StandardError => e
    warn "env: #{e.message}"
    exit 1
  end
end
