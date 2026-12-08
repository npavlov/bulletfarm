require 'json'
require 'time'
require 'tempfile'
require 'tmpdir'

# Clarifying questions, the same for the Architect (full flow) and Solo
# (direct flow). The clarify step's gate records the questions; with none it
# closes the parked answers step at once, otherwise the run waits until the
# operator's answer closes it. The questions and answers are a run artifact: questions.json beside
# the receipts and questions.md committed in the spec folder.
module PipelineClarify
  MODES = %w[ask assume].freeze
  CLARIFY_ROLE = {'full' => 'architect', 'direct' => 'solo'}.freeze

  # Runs dispatched before the clarify step existed never ask.
  def questions_mode
    mode = @meta.fetch('bf.questions', 'assume')
    raise 'unknown questions mode' unless MODES.include?(mode)
    mode
  end

  # Ask once per run: only the first planning generation of a full run and the
  # first build of a direct run. Revisions and rework reuse the answers.
  def clarify_vars(first_pass)
    role = CLARIFY_ROLE.fetch(field('flow'))
    gate = command('/bin/bash', File.join(__dir__, 'clarify-gate.sh'), 'install',
                   @city, @name, @rig, @base, @run, role).strip
    {'questions' => first_pass ? questions_mode : 'assume', 'clarify_gate' => gate,
     'parking' => "#{@name}/bulletfarm.unit-root"}
  end

  def questions_file
    File.join(@city, '.gc/bulletfarm/receipts', @run, 'questions.json')
  end

  def verify_clarify(iteration, receipt_path)
    receipt = JSON.parse(File.read(receipt_path))
    flow = field('flow')
    raise 'clarify receipt role does not match the flow' unless receipt['role'] == CLARIFY_ROLE.fetch(flow)
    raise 'clarify receipt spec_dir disagrees with the run' unless receipt['spec_dir'] == @spec
    questions = receipt.fetch('questions')
    expected = (1..questions.size).map { |i| "q#{i}" }
    raise 'question ids must be q1, q2, ... in order' unless questions.map { |q| q['id'] } == expected
    root = record(iteration).fetch('metadata').fetch('gc.root_bead_id')
    recorded = File.file?(questions_file) ? JSON.parse(File.read(questions_file)) : nil
    # Settled questions are final. Before that, a retried check of the same
    # attempt keeps what it recorded, and a new attempt after a failed check
    # replaces the questions of the attempt that failed.
    if @meta['bf.questions_state'].to_s != ''
      return state if recorded && recorded['bead_id'] == receipt['bead_id']
      raise 'questions are already settled for this run'
    end
    if recorded && recorded['bead_id'] == receipt['bead_id']
      questions = recorded.fetch('questions')
    else
      write_questions('run_id' => @run, 'role' => receipt['role'], 'bead_id' => receipt['bead_id'],
                      'summary' => receipt['summary'], 'notes' => receipt['notes'].to_s,
                      'asked_at' => Time.now.utc.iso8601, 'questions' => questions)
    end
    update('questions_commit' => commit_questions("Record clarifying questions for #{@run}"))
    step = answers_step(root)
    if questions.empty?
      close_answers(step, 'No clarifying questions')
      update('questions_state' => 'none', 'questions_count' => 0)
      return state
    end
    unless field('phase') == 'awaiting_answers'
      update('questions_resume_phase' => field('phase'))
    end
    update('questions_state' => 'waiting', 'questions_count' => questions.size,
           'questions_step' => step, 'phase' => 'awaiting_answers')
    state
  end

  # The parked answers step of the clarify step's own workflow.
  def answers_step(root)
    # A plain step records its full step reference in gc.step_id, so find it
    # by the pack's own marker within the clarify step's workflow.
    rows = JSON.parse(command(*@bd, 'list', '--all', '--limit', '0', '--metadata-field', "gc.root_bead_id=#{root}",
                              '--metadata-field', 'bf.action=answers', '--json'))
    rows.reject! { |r| r.fetch('metadata', {})['gc.step_ref'].to_s.include?('.iteration.') }
    raise 'cannot find the answers step of the clarify workflow' unless rows.size == 1
    rows.first.fetch('id')
  end

  def close_answers(step, reason)
    command(*@bd, 'close', step, '--reason', reason) unless record(step)['status'] == 'closed'
  end

  def read_questions_snapshot
    item = record(@run)
    @meta = item.fetch('metadata', {}) || {}
    raise 'expected a feature run on this rig' unless item['issue_type'] == 'convoy' &&
      %w[full direct].include?(@meta['bf.flow']) && @meta['bf.rig'] == @name
    read_questions
  end

  def read_questions
    data = File.file?(questions_file) ? JSON.parse(File.read(questions_file)) : {'questions' => []}
    {'run_id' => @run, 'phase' => @meta.fetch('bf.phase', ''), 'flow' => @meta.fetch('bf.flow', 'full'),
     'mode' => @meta.fetch('bf.questions', 'assume'), 'state' => @meta.fetch('bf.questions_state', 'none'),
     'role' => data['role'], 'summary' => data['summary'], 'notes' => data['notes'],
     'asked_at' => data['asked_at'], 'answered_at' => data['answered_at'], 'answered_by' => data['answered_by'],
     'questions' => data.fetch('questions'), 'path' => File.join(@meta.fetch('bf.spec_dir', ''), 'questions.md')}
  end

  # answers: {"q1" => "text"}; with defaults, unanswered questions take the
  # agent's own default. Without defaults every question needs an answer.
  def answer(answers, defaults, by)
    raise 'run is not waiting for answers' unless field('phase') == 'awaiting_answers'
    data = JSON.parse(File.read(questions_file))
    ids = data.fetch('questions').map { |q| q.fetch('id') }
    unknown = answers.keys - ids
    raise "unknown question #{unknown.first}" unless unknown.empty?
    data['questions'].each do |q|
      text = answers[q['id']].to_s.strip
      if text.empty?
        raise "question #{q['id']} needs an answer (or accept the defaults)" unless defaults
        q['answer'] = q.fetch('default')
        q['answer_source'] = 'default'
      else
        raise "answer to #{q['id']} is too long" if text.length > 4000
        q['answer'] = text
        q['answer_source'] = 'operator'
      end
    end
    data['answered_at'] = Time.now.utc.iso8601
    data['answered_by'] = by
    write_questions(data)
    update('questions_commit' => commit_questions("Record answers to clarifying questions for #{@run}"))
    close_answers(field('questions_step'), "Answered by #{by}")
    update('questions_state' => 'answered', 'phase' => field('questions_resume_phase'))
    read_questions
  end

  def write_questions(data)
    FileUtils.mkdir_p(File.dirname(questions_file))
    Tempfile.create('questions', File.dirname(questions_file)) do |tmp|
      tmp.write(JSON.pretty_generate(data))
      tmp.close
      File.rename(tmp.path, questions_file)
    end
  end

  def render_questions(data)
    lines = ['# Clarifying questions', '']
    lines << "Asked by the #{data['role'] == 'solo' ? 'Solo developer' : 'Architect'} before #{data['role'] == 'solo' ? 'the code' : 'the design'}."
    lines << ''
    lines << data['summary'].to_s.strip << '' unless data['summary'].to_s.strip.empty?
    unless data['notes'].to_s.strip.empty?
      lines << '## Findings' << '' << data['notes'].to_s.strip << ''
    end
    if data.fetch('questions').empty?
      lines << 'No questions: the spec was clear enough to proceed.'
    end
    data.fetch('questions').each do |q|
      lines << "## #{q['id']}. #{q['question'].strip}" << ''
      lines << "Why it matters: #{q['why'].strip}" << ''
      lines << "Default: #{q['default'].strip}" << ''
      if q['answer']
        source = q['answer_source'] == 'default' ? ' (accepted default)' : ''
        lines << "Answer#{source}: #{q['answer'].strip}" << ''
      else
        lines << 'Answer: awaiting the operator.' << ''
      end
    end
    lines.join("\n").rstrip + "\n"
  end

  # Commit questions.md to the run branch with a private index, so an
  # unrelated staged change never enters this commit (as commit_design does).
  def commit_questions(message)
    data = JSON.parse(File.read(questions_file))
    bytes = render_questions(data)
    path = File.join(@spec, 'questions.md')
    raise 'questions.md must not be a symlink' if File.symlink?(path)
    File.binwrite(path, bytes)
    git = ['git', '-C', @tree]
    relative = path.delete_prefix(@tree + '/')
    old = command(*git, 'rev-parse', 'HEAD').strip
    blob = command(*git, 'hash-object', '-w', '--stdin', input: bytes).strip
    Dir.mktmpdir('bf-questions-index') do |dir|
      index = {'GIT_INDEX_FILE' => File.join(dir, 'index')}
      command(index, *git, 'read-tree', old)
      command(index, *git, 'update-index', '--add', '--cacheinfo', '100644', blob, relative)
      tree = command(index, *git, 'write-tree').strip
      if tree != command(*git, 'rev-parse', "#{old}^{tree}").strip
        commit = command(*git, '-c', 'user.name=Bullet Farm', '-c', 'user.email=noreply@users.noreply.github.com',
          'commit-tree', tree, '-p', old, '-m', message).strip
        command(*git, 'update-ref', "refs/heads/#{@branch}", commit, old)
        old = commit
      end
      command(*git, '--literal-pathspecs', 'reset', '-q', old, '--', relative)
    end
    old
  end
end
