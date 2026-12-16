# The end of a failed check's log, small enough for an agent to read and with
# credentials removed. Reads the log on stdin, prints {excerpt, truncated}.
# The log belongs to the project's CI: it is data, never an instruction.
require 'json'

module LogExcerpt
  LINES = 80
  BYTES = 8 * 1024
  LINE = 500
  # Redaction sees this many lines before the excerpt, so a key that starts
  # above it is still recognized.
  CONTEXT = 400
  HIDDEN = '[redacted]'

  TOKENS = [
    /\bgh[pousr]_[A-Za-z0-9]{16,}/, /\bgithub_pat_\w{16,}/, /\bgl(?:pat|oas|dt|rt|cbt|ptt|ft|soat|imt|agent)-[\w.-]{12,}/,
    /\b(?:AKIA|ASIA)[A-Z0-9]{16}\b/, /\bxox[a-z]-[\w-]{10,}/, /\b(?:sk|rk|pk)[-_][\w-]{20,}/, /\bnpm_[A-Za-z0-9]{20,}/,
    /\bAIza[\w-]{30,}/, /\beyJ[\w-]{5,}\.[\w-]{5,}\.[\w-]*/
  ].freeze
  NAME = /(?:password|passwd|passphrase|secret|token|credentials?|(?:api|access|secret|private|signing|encryption)[_-]?key)/i

  module_function

  def redact(text)
    text = text.gsub(/-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)/m, HIDDEN)
    # The key began before the part of the log that is read.
    text = text.sub(/\A.*-----END [A-Z ]*PRIVATE KEY-----/m, HIDDEN)
    TOKENS.each { |pattern| text = text.gsub(pattern, HIDDEN) }
    text = text.gsub(%r{(\b[a-z][a-z0-9+.-]*://)[^/\s@]+@}i) { $1 + HIDDEN + '@' }
    text = text.gsub(/(\bauthorization["']?[ \t]*[:=][ \t]*)\S.*$/i) { $1 + HIDDEN }
    text = text.gsub(%r{\b(bearer|basic)[ \t]+[\w+/.~-]{8,}=*}i) { "#{$1} #{HIDDEN}" }
    text = text.gsub(/(--?[\w-]*#{NAME})(=|[ \t]+)("[^"\n]*"|'[^'\n]*'|\S+)/) { $1 + $2 + HIDDEN }
    text.gsub(/((?:\b|_)#{NAME}["']?[ \t]*(?:=>|[:=])[ \t]*)("[^"\n]*"|'[^'\n]*'|[^\s,;]+)/) { $1 + HIDDEN }
  end

  # Terminal codes, the runner's timestamps and section marks say nothing
  # about the failure.
  def plain(line)
    line = line.gsub(/\e\[[0-9;?]*[ -\/]*[@-~]/, '').gsub(/section_(?:start|end):\d+:[^\r\n]*\r?/, '')
    line = line.sub(/\A﻿/, '').sub(/\A\d{4}-\d\d-\d\dT[\d:.]+Z (?:\d\d[OE][+ ]? ?)?/, '')
    line.sub(/\r+\z/, '').split("\r").last.to_s.gsub(/[^[:print:]\t]/, '').rstrip
  end

  # The line that says the job failed: what follows is the runner's cleanup.
  def failure(lines)
    lines.index { |l| l.include?('##[error]Process completed with exit code') } ||
      lines.rindex { |l| l.include?('##[error]') } || lines.rindex { |l| l.match?(/ERROR: Job failed/) } || lines.size - 1
  end

  def call(bytes)
    lines = bytes.dup.force_encoding(Encoding::UTF_8).scrub('').split("\n")
    return {'excerpt' => '', 'truncated' => false} if lines.empty?
    last = failure(lines)
    first = [last - LINES - CONTEXT, 0].max
    kept = redact(lines[first..last].map { |l| plain(l) }.join("\n")).split("\n")
    cut = first.positive? || kept.size > LINES
    kept = kept.last(LINES).map do |line|
      next line if line.size <= LINE
      cut = true
      line[0, LINE] + '…'
    end
    while kept.sum { |l| l.bytesize + 1 } > BYTES
      kept.shift
      cut = true
    end
    {'excerpt' => kept.join("\n").strip, 'truncated' => cut}
  end
end

puts JSON.generate(LogExcerpt.call(STDIN.binmode.read)) if $PROGRAM_NAME == __FILE__
