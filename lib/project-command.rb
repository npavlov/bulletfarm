# Run one command of the project profile and tell a program that is not there
# from a check that failed. The first is a setting a person fixes; an agent
# working again cannot, so the gate stops the step for it (lib/gate-halt.rb).
require 'open3'

module ProjectCommand
  # code: the exit status. missing: the programs the command could not find,
  # or nil when it ran everything it needs.
  Result = Struct.new(:code, :missing)
  TAIL = 8192
  # How a shell, env and make say that a program is not on PATH.
  NOT_FOUND = [
    /\A\S*: (?:line \d+: )?(\S+): command not found\z/,
    /\A\S+: (?:line )?\d+: (\S+): not found\z/,
    /\A\S*sh: (\S+): not found\z/,
    /\A\S*zsh:(?:\d+:)? command not found: (\S+)\z/,
    /\Aenv: ['‘]?([^\s'’:]+)['’]?: No such file or directory\z/,
    /\Ag?make(?:\[\d+\])?: (\S+): (?:No such file or directory|Command not found)\z/,
  ].freeze

  module_function

  # Its output passes through to OUT and ERR while it runs.
  def run(command, tree, env: {}, out: STDOUT, err: STDERR)
    tail = ''.b # of both streams, in the order they arrive
    lock = Mutex.new
    status = Open3.popen3(env, '/bin/bash', '-c', command, chdir: tree) do |stdin, stdout, stderr, child|
      stdin.close
      copies = [[stdout, out], [stderr, err]].map do |from, to|
        Thread.new do
          copy(from, to) do |chunk|
            lock.synchronize { tail = (tail + chunk).then { |text| text.byteslice([text.bytesize - TAIL, 0].max, TAIL) } }
          end
        end
      end
      result = child.value
      # A server the command left behind may hold its output open.
      copies.each { |thread| thread.join(2) }
      result
    end
    code = status.exitstatus || 128 + status.termsig
    Result.new(code, missing_programs(code, tail, tree))
  end

  def copy(from, to)
    loop do
      chunk = from.readpartial(16_384)
      to.write(chunk)
      to.flush
      yield chunk
    end
  rescue EOFError, IOError
    nil
  end

  # Exit 127, or 126 for a program that cannot be executed, is the shell's own
  # answer. A build tool or script in between ends with its own status and the
  # shell's message last (make: exit 2), so the end of the output counts too,
  # but only for a program that really is not on PATH: the output of a failed
  # test may say anything.
  def missing_programs(code, tail, tree)
    return if code.zero?
    lines = tail.dup.force_encoding('UTF-8').scrub('?').gsub(/\e\[[0-9;]*m/, '').lines.map(&:strip).reject(&:empty?)
    named = lines.last(5).flat_map { |line| NOT_FOUND.map { |pattern| line[pattern, 1] }.compact }
    missing = absent(named.uniq, tree)
    missing unless missing.empty? && ![126, 127].include?(code)
  end

  # Those of NAMES this process's PATH does not have. A path is the project's
  # own file, not a tool.
  def absent(names, tree)
    names.reject do |name|
      name.include?('/') ||
        system('/bin/bash', '-c', 'command -v -- "$1" >/dev/null 2>&1', 'find', name, chdir: tree)
    end
  end

  # Why the gate stops, for a person: the missing program and the two fixes.
  def missing_reason(name, command, missing)
    what = if missing.empty? then "#{name} could not run, because a program it starts is missing or not executable (`#{command[0, 200]}`)"
           else "#{name} needs #{missing.join(', ')}, which gates do not find on their PATH" end
    "#{what}. Install it, or run bulletfarm profile verify from a shell that finds it: gates then search that shell's folders too"
  end

  # The programs COMMAND certainly starts by name, read without running it:
  # the first word of each part joined by &&, ;, | or a new line. A part that
  # may fail (||) is left out, and so is everything after one that can change
  # PATH. Shell syntax this does not follow leaves only the first word.
  def named(command)
    text = command.gsub(/\\\n/, ' ').gsub(/'[^']*'|"(?:\\.|[^"\\])*"/m, '"Q"').gsub(/(^|\s)#[^\n]*/, '\1')
    parts = text.split(/&&|;|\n|(?<![<>&|])&(?![&>])/)
    parts = parts.first(1) if text.match?(/[`(){}]|<<|\bcase\b/)
    names = []
    parts.each do |part|
      words = part.split(/(?<!>)\|+&?/).map { |segment| segment.strip.sub(/\A(?:[A-Za-z_]\w*=[^\s(`]*\s+)+/, '') }
      break if part.match?(/\bPATH=/) || words.any? { |segment| segment.match?(/\A(?:\.|source|eval|export|alias)(?:\s|\z)/) }
      next if part.include?('||')
      names.concat(words.map { |segment| segment[/\A([A-Za-z0-9_][A-Za-z0-9_+.\-]*)(?=[\s<>]|\z)/, 1] })
    end
    names.compact.uniq
  end
end
