# Resolve only added and removed lines in the immutable review patch.
module ReviewAnchors
  HUNK = /\A@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.freeze

  module_function

  def parse(patch)
    files = []
    file = nil
    old_line = new_line = nil
    hunk = false
    patch.each_line.with_index(1) do |text, patch_line|
      line = text.chomp
      if line.start_with?('diff --git ')
        file = {:old_path => nil, :path => nil, :positions => {}}
        files << file
        hunk = false
      elsif file && (match = HUNK.match(line))
        old_line = Integer(match[1])
        new_line = Integer(match[2])
        hunk = true
      elsif hunk
        case line.byteslice(0, 1)
        when ' '
          old_line += 1
          new_line += 1
        when '-'
          file.fetch(:positions)[[old_line, 'old']] = patch_line
          old_line += 1
        when '+'
          file.fetch(:positions)[[new_line, 'new']] = patch_line
          new_line += 1
        when '\\'
          # The no-newline marker does not advance either source position.
        else
          hunk = false
        end
      elsif file && line.start_with?('--- ')
        file[:old_path] = header_path(line[4..-1])
      elsif file && line.start_with?('+++ ')
        file[:path] = header_path(line[4..-1])
      end
    end
    files
  end

  def header_path(value)
    value == '/dev/null' ? nil : value.sub(/\A[ab]\//, '')
  end

  def changed_position(patch, path, side, line)
    unless path.is_a?(String) && !path.empty? && %w[old new].include?(side) &&
           line.is_a?(Integer) && line.positive?
      raise ArgumentError, 'finding has an invalid publication position'
    end
    path_key = side == 'old' ? :old_path : :path
    matches = parse(patch).select { |file| file[path_key] == path }
    position = matches.size == 1 && matches.first.fetch(:positions)[[line, side]]
    unless position
      raise ArgumentError, "finding is not anchored to a changed #{side} line: #{path}:#{line}"
    end
    {'file' => path, 'side' => side, 'line' => line}
  end

  def diff_position(patch, patch_line)
    parse(patch).each do |file|
      file.fetch(:positions).each do |position, numbered_line|
        next unless numbered_line == patch_line
        line, side = position
        path = file.fetch(side == 'old' ? :old_path : :path)
        raise ArgumentError, 'proof has no publication path' unless path
        return {'file' => path, 'side' => side, 'line' => line}
      end
    end
    raise ArgumentError, 'proof must cite an added or removed diff line'
  end

  def proof_position(proof, patch)
    if proof['source'] == 'file'
      {'file' => proof.fetch('path'), 'side' => 'new', 'line' => proof.fetch('line')}
    else
      diff_position(patch, proof.fetch('line'))
    end
  end

  def bind_proof(proof, anchor, patch)
    position = proof_position(proof, patch)
    claimed = {'file' => anchor.fetch('file'), 'side' => anchor.fetch('side'), 'line' => anchor.fetch('line')}
    unless position == claimed
      raise ArgumentError, 'proof does not match the claimed file, line and side'
    end
    changed_position(patch, claimed.fetch('file'), claimed.fetch('side'), claimed.fetch('line'))
  end
end
