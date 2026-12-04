require_relative '../../lib/env-isolation'
require 'json'

# One child supervises the profile commands and owns their process groups.
# A file lock identifies a live instance, so a stale PID cannot signal
# another process. Stop requests also work while readiness is pending.
class Preview
  def initialize(root, rig, run)
    @run = run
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
    wait_for { |s| s['state'] != 'starting' }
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

  def wait_for
    deadline = now + 50
    loop do
      snapshot = status
      return snapshot if yield(snapshot)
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

  def check(command, tree, environment, timeout)
    pid = launch(command, tree, environment)
    deadline = now + timeout
    loop do
      _, result = Process.waitpid2(pid, Process::WNOHANG)
      return result.success? if result
      break if now >= deadline
      sleep 0.05
    end
    false
  ensure
    terminate(pid)
  end

  def supervise(tree, profile)
    stopping = false
    %w[TERM INT HUP].each { |sig| Signal.trap(sig) { stopping = true } }
    commands = profile.fetch('commands')
    config = profile.fetch('environment')
    error = ''
    PreviewIsolation.with_instance(@dir, @ports, @run, config.fetch('url')) do |env|
      begin
        pid = launch(commands.fetch('start'), tree, env)
        deadline = now + 30
        until stopping || File.exist?(@stop)
          break if check(config.fetch('health'), tree, env, 2)
          raise 'The build did not pass its health check within 30 seconds.' if now >= deadline
          sleep 0.25
        end
        unless stopping || File.exist?(@stop)
          save('running', '', env.fetch('BF_ENV_URL'))
          next_check = now + 5
          until stopping || File.exist?(@stop)
            if now >= next_check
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
          ok = check(commands.fetch('stop'), tree, env, 5) if File.directory?(tree)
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
    if (action == 'start' && state['state'] != 'running') || (action == 'stop' && state['state'] == 'failed')
      warn "env: #{state['message'].empty? ? state['state'] : state['message']}"
      exit 1
    end
  rescue StandardError => e
    warn "env: #{e.message}"
    exit 1
  end
end
