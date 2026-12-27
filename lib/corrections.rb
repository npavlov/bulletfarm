require 'json'
require 'open3'
require 'tempfile'
require 'time'

# What the operator changes in a run's inputs: spec files together with the
# answers to its clarifying questions (`bulletfarm answer --spec`), and later
# an answer, a fact or a spec file (`bulletfarm correct`).
#
# The run branch holds the result, so every later step reads it where it reads
# the spec: the corrected files themselves, and questions.md with each
# correction beside the answer it replaces. bf.answers_revision on the run
# numbers the corrections. The Architect's receipt names the revision its
# design follows; lib/receipt.sh and the planning gate refuse an older one, and
# the review gate returns a design that was corrected while it was reviewed.
# Everything here runs under the run's lock (DesignFlow#with_run), as those
# gates do, so a correction is never recorded unseen by both.
module PipelineCorrections
  # Larger files are changed on the target branch, not in an answer.
  SPEC_FILE_LIMIT = 262_144
  SPEC_TOTAL_LIMIT = 1_048_576
  NOTE_LIMIT = 16_384
  # The pipeline writes these files of the spec folder itself.
  OWN_FILES = %w[questions.md design.md criteria-changes.md].freeze
  # While the Architect writes or a design waits for its verdict. Afterwards
  # units are built from the accepted design.
  DESIGN_PHASES = %w[planning replanning reviewing awaiting_approval].freeze

  def answers_revision
    @meta['bf.answers_revision'].to_i
  end

  # The revision the design under review or approval follows.
  def design_answers_revision
    @meta['bf.design_answers_revision'].to_i
  end

  def corrections_pending?
    design_answers_revision < answers_revision
  end

  def current_answer(data, question)
    last = data.fetch('corrections').select { |c| c['question'] == question['id'] }.last
    last ? last['text'] : question['answer']
  end

  # request: {"answers" => {"q1" => text}, "note" => text, "spec" => {name => file}}
  def correct(request, by)
    refusal = correction_refusal
    raise refusal if refusal
    answers, note, files = request.fetch('answers', {}), request['note'].to_s.strip, request.fetch('spec', {})
    raise 'answers must map question ids to text' unless answers.is_a?(Hash) && answers.values.all? { |v| v.is_a?(String) }
    raise "the note is longer than #{NOTE_LIMIT / 1024} KiB" if note.bytesize > NOTE_LIMIT
    data = load_questions
    entries = answers.map { |id, text| corrected_answer(data, id, text.strip) }
    entries << {'text' => note} unless note.empty?
    edits = spec_edits(files)
    entries += files.keys.map { |name| {'spec' => name} }
    raise 'give a corrected answer, a note or a spec file' if entries.empty?
    revision = answers_revision + 1
    stamp = {'revision' => revision, 'at' => Time.now.utc.iso8601, 'by' => by}
    data['corrections'] += entries.map { |entry| stamp.merge(entry) }
    write_questions(data)
    commit = commit_questions("Record a correction by the operator for #{@run}", edits)
    # From here on the correction counts, and no gate accepts a design without it.
    update('questions_commit' => commit, 'answers_revision' => revision)
    if field('phase') == 'awaiting_approval'
      send_back((['The operator corrected what the design starts from.'] + correction_lines(design_answers_revision)).join("\n"))
    end
    read_questions
  end

  def corrected_answer(data, id, text)
    question = data.fetch('questions').find { |q| q['id'] == id } || raise("unknown question #{id}")
    raise "the corrected answer to #{id} is empty" if text.empty?
    raise "the corrected answer to #{id} is too long" if text.length > 4000
    raise "the answer to #{id} is already that" if text == current_answer(data, question).to_s.strip
    {'question' => id, 'text' => text}
  end

  # Why the run takes no correction now, naming the verb that helps; nil when
  # it takes one.
  def correction_refusal
    rework = "correct it with bulletfarm rework #{@run} --note TEXT once the draft is published"
    phase = @meta['bf.phase'].to_s
    return "run #{@run} was aborted" if phase == 'aborted'
    return "run #{@run} is finished; bulletfarm rework #{@run} --note TEXT reopens it with a correction" if @item['status'] == 'closed'
    return 'run is being aborted' if @meta['bf.abort_requested'].to_s == 'true'
    return "the run waits for its answers; give them with bulletfarm answer #{@run}" if phase == 'awaiting_answers'
    return "the run has not started; continue it with bulletfarm resume #{@run}" if %w[preparing queuing].include?(phase)
    if @meta['bf.flow'] == 'full'
      return if DESIGN_PHASES.include?(phase)
      return "the accepted design is being implemented; #{rework}"
    end
    # Solo commits on the run branch while it codes: a correction could collide
    # with its commits or be missed. A direct run takes one only when it stopped.
    return "the run's work is verified and only its publication is left; #{rework}" unless @meta['bf.verified_head'].to_s.empty?
    root = @meta['bf.build_workflow'].to_s
    return if %w[implementing testing].include?(phase) && !root.empty? && record(root)['status'] == 'closed'
    "Solo already works from the earlier answers, so a correction could be missed; #{rework}"
  end

  def refuse_finished_correction
    @item = record(@run)
    @meta = @item.fetch('metadata', {}) || {}
    raise correction_refusal if @item['issue_type'] == 'convoy' && @item['status'] == 'closed'
  end

  # Solo passed before the last correction, or never.
  def corrected_since_solo?
    @meta['bf.solo_answers_revision'].to_i < answers_revision
  end

  # --- what an agent is told ---------------------------------------------------

  # What RECEIPT's design does not follow yet, or nil.
  def unfollowed(receipt)
    followed = receipt['answers_revision'].to_i
    return if followed >= answers_revision
    (["the operator corrected what this design starts from (questions.md, revision #{answers_revision}; the receipt follows #{followed}):"] +
      correction_lines(followed) +
      ["Revise design.md to follow this, then finish with answers_revision #{answers_revision} and the new design_sha256 in the receipt."]).join("\n")
  end

  def unfollowed_corrections(file)
    @meta = record(@run).fetch('metadata', {}) || {}
    unfollowed(JSON.parse(File.read(file)))
  end

  def correction_lines(after)
    load_questions.fetch('corrections').select { |c| c['revision'] > after }.map do |c|
      if c['question'] then "The answer to #{c['question']} is now: #{c['text']}"
      elsif c['spec'] then "The spec file #{c['spec']} changed: read it again."
      else "Fact from the operator: #{c['text']}"
      end
    end
  end

  # The corrections that answer no question; those stand below their question.
  def render_corrections(corrections)
    facts, files = corrections.reject { |c| c['question'] }.partition { |c| c['text'] }
    lines = []
    lines << '## Facts from the operator' << '' unless facts.empty?
    facts.each { |c| lines << "(revision #{c['revision']}) #{c['text']}" << '' }
    lines << '## Spec files the operator changed' << '' unless files.empty?
    files.each { |c| lines << "#{c['spec']} (revision #{c['revision']})" << '' }
    lines
  end

  # --- the run's spec files ----------------------------------------------------

  # The files an operator may change: {name in the spec folder => git mode}.
  # Only files committed on the run branch, so no other path can be named.
  def spec_entries
    raise "the spec folder of this run is the whole repository; change the spec on the target branch" if @spec == @tree
    prefix = @spec.delete_prefix(@tree + '/') + '/'
    listing = command('git', '-C', @tree, '--literal-pathspecs', 'ls-tree', '-r', '-z', 'HEAD', '--', prefix)
    listing.b.split("\0").each_with_object({}) do |line, files|
      about, path = line.force_encoding('UTF-8').split("\t", 2) if line.force_encoding('UTF-8').valid_encoding?
      next unless path
      mode = about.split.first
      name = path.delete_prefix(prefix)
      files[name] = mode if %w[100644 100755].include?(mode) && !own_file?(name)
    end
  end

  # A case-insensitive file system has one file for both spellings.
  def own_file?(name)
    OWN_FILES.include?(name.downcase)
  end

  # NAME's file in the checkout: regular, and reached through no symlink.
  def spec_file(name)
    path = @spec
    name.split('/').each do |part|
      path = File.join(path, part)
      raise "#{name} is reached through a symbolic link" if File.symlink?(path)
    end
    raise "#{name} is not a regular file in the run worktree" unless File.file?(path)
    raise "#{name} is outside the spec folder" unless File.realpath(path).start_with?(@spec + '/')
    path
  end

  def spec_text(bytes)
    text = bytes.dup.force_encoding('UTF-8')
    text if text.valid_encoding? && !text.include?("\0")
  end

  # For the operator to read and edit. Content is left out for what is no text
  # or too large.
  def spec_files
    locate_checkout unless @tree
    total = 0
    spec_entries.keys.sort.map do |name|
      path = spec_file(name)
      size = File.size(path)
      text = spec_text(File.binread(path)) if size <= SPEC_FILE_LIMIT && total + size <= SPEC_TOTAL_LIMIT
      total += size if text
      {'path' => name, 'content' => text}.compact
    end
  rescue RuntimeError, SystemCallError
    [] # The checkout is gone or holds something else: nothing to edit there.
  end

  # Check FILES ({name => file with the new text}) before anything is written:
  # {path in the repository => {bytes, mode, file}}.
  def spec_edits(files)
    raise 'spec must map files of the spec folder to their new text' unless files.is_a?(Hash) && files.values.all? { |v| v.is_a?(String) }
    return {} if files.empty?
    known = spec_entries
    files.to_h do |name, source|
      raise "#{name} is written by the pipeline and cannot be changed this way" if own_file?(name)
      mode = known[name] || raise("#{name} is not a file of this run's spec folder, which has: #{known.keys.sort.join(', ')}")
      raise "cannot read the new text of #{name} from #{source}" unless File.file?(source)
      raise "the new text of #{name} is longer than #{SPEC_FILE_LIMIT / 1024} KiB" if File.size(source) > SPEC_FILE_LIMIT
      bytes = File.binread(source)
      text = spec_text(bytes) || raise("the new text of #{name} must be UTF-8")
      raise "the new text of #{name} is empty" if text.strip.empty?
      file = spec_file(name)
      path = file.delete_prefix(@tree + '/')
      raise "#{path} has uncommitted changes in the run worktree #{@tree}; commit or undo them first" unless
        File.binread(file) == bytes || spec_committed?(path)
      [path, {bytes: bytes, mode: mode, file: file}]
    end
  end

  def spec_committed?(path)
    _, status = Open3.capture2e('git', '-C', @tree, '--literal-pathspecs', 'diff', '--quiet', 'HEAD', '--', path)
    raise "cannot compare #{path} with the run branch" unless [0, 1].include?(status.exitstatus)
    status.success?
  end

  # Replaces each file in its own directory: a rename never follows a link.
  def write_spec_edits(edits)
    edits.each_value do |edit|
      Tempfile.create('.spec', File.dirname(edit.fetch(:file))) do |tmp|
        tmp.binmode
        tmp.write(edit.fetch(:bytes))
        tmp.chmod(edit.fetch(:mode) == '100755' ? 0755 : 0644)
        tmp.close
        File.rename(tmp.path, edit.fetch(:file))
      end
    end
  end
end
