require 'digest'
require 'fileutils'
require 'json'
require 'open3'

PACK, CITY, RIG = ARGV
NATIVE = ['gc', '--city', CITY, '--rig', 'fixture']
BD = NATIVE + ['bd']
CLI = [File.join(PACK, 'bin/bulletfarm'), '--city', CITY, '--rig', 'fixture']

def cmd(*args)
  out, err, status = Open3.capture3(*args)
  raise "#{args.inspect}: #{err} #{out}" unless status.success?
  out.strip
end

def rows(*args)
  JSON.parse(cmd(*BD, *args, '--json'))
end

def finish(step, role, content)
  bead = step.fetch('id')
  m = step.fetch('metadata')
  data = {'receipt' => "bulletfarm/#{role}/v1", 'role' => role, 'run_id' => @run,
          'bead_id' => bead, 'attempt' => Integer(m.fetch('gc.attempt')), 'status' => 'done',
          'summary' => "Fixture #{role} completed."}.merge(content)
  path = File.join(@receipts, "#{bead}.json")
  File.write(path, JSON.generate(data))
  cmd('/bin/bash', File.join(PACK, 'lib/receipt.sh'), 'finish', CITY, 'fixture', role, path, @run, bead, data['attempt'].to_s)
end

# The description the publication gate last sent to the fake forge.
def published_description(method)
  forge = File.join(File.dirname(CITY), 'forge')
  call = File.readlines(File.join(forge, 'calls')).map(&:split).select { |_, m, path| m == method && path.match?(%r{/pulls(/10)?\z}) }.last
  raise "the gate sent no #{method}" unless call
  JSON.parse(File.read(File.join(forge, "body.#{call.first}.json"))).fetch('body')
end

def clarify(step, role)
  bead = step.fetch('id')
  m = step.fetch('metadata')
  question = {'id'=>'q1','question'=>'Should the second field be optional?','why'=>'It decides the validation rule.',
              'default'=>'Required, like the first field.'}
  data = {'receipt'=>'bulletfarm/clarify/v1','role'=>role,'run_id'=>@run,'bead_id'=>bead,
          'attempt'=>Integer(m.fetch('gc.attempt')),'status'=>'done','summary'=>'Fixture clarify completed.',
          'spec_dir'=>@spec,'notes'=>'Fields live in src/.','questions'=>@rework ? [] : [question]}
  path = File.join(@receipts, "#{bead}.json")
  File.write(path, JSON.generate(data))
  cmd('/bin/bash', File.join(PACK, 'lib/receipt.sh'), 'finish', CITY, 'fixture', 'clarify', path, @run, bead, data['attempt'].to_s)
  @asked = true
end

def work(step, role)
  raise "resuming the publication started #{role} work" if @resumed
  return clarify(step, role) if step.fetch('metadata')['bf.action'] == 'clarify'
  raise "#{role} worked in a light rework" if @light && role != 'solo'
  case role
  when 'solo'
    raise 'Solo worked in a full round' unless @light
    git = ['git','-C',@tree]
    raise 'the changed criterion was not committed first' unless File.read(File.join(@spec,'criteria-changes.md')).include?("> #{CHANGED}")
    File.write(File.join(@tree,'src/second'),"Light second\n")
    cmd(*git,'add','--','src/second')
    cmd(*git,'commit','-qm','Show the second field as text')
    finish(step,role,{'worktree'=>@tree,'branch'=>"bulletfarm/run-#{@run}",
      'commits'=>[{'sha'=>cmd(*git,'rev-parse','HEAD'),'subject'=>'Show the second field as text'}],
      'files'=>[{'path'=>'src/second','status'=>'modified'}],
      'commands'=>[{'name'=>'test','command'=>'test -f specs/report/source.md','exit_code'=>0}],
      'acceptance'=>[{'criterion'=>CHANGED,'met'=>true,'evidence'=>'Read it as text.','commands'=>['test'],'test_ids'=>['second-text']}]})
  when 'architect'
    raise 'the Architect designed before its questions were asked' unless @asked
    raise 'the Architect designed before the operator answered' unless @answered
    @units = %w[first second].map do |id|
      {'id'=>id,'title'=>"Deliver #{id}",'surface'=>["src/#{id}"],'acceptance'=>["Read #{id}"],'needs'=>id == 'first' ? [] : ['first']}
    end
    plan = {'schema'=>2,'token_budget'=>1000,'not_needed'=>[],'units'=>@units}
    @units.first.merge!('role'=>'backend','tester'=>true)
    @units.last.merge!('role'=>'security','tester'=>false,'security_acceptance'=>['Reject a malformed second field without exposing stored data.'])
    design = File.join(@spec,'design.md')
    File.write(design, "Implement two record fields and expose them separately.\n\n```bulletfarm-plan\n#{JSON.generate(plan)}\n```\n")
    receipt = {'mode'=>'manual','spec_dir'=>@spec,'design_path'=>design,'design_sha256'=>Digest::SHA256.file(design).hexdigest,
               'unit_ids'=>%w[first second],'single_agent'=>false,'replanned'=>false,'questions'=>[],'dispatch'=>nil}
    # The operator corrects an answer while the design is being written: a design
    # that does not follow the correction cannot be finished.
    cmd(*CLI,'correct',@run,'--answer','q1=Optional; reject every malformed value.','--json')
    begin
      finish(step,role,receipt)
      raise ScriptError, 'a design from before the correction was finished'
    rescue RuntimeError => e
      raise unless e.message.include?('reject every malformed value') && e.message.include?('answers_revision 1')
    end
    finish(step,role,receipt.merge('answers_revision'=>1))
  when 'design-reviewer'
    raise 'implementation started before independent review' unless @tips.empty?
    assignment = rows('show', step.fetch('metadata').fetch('bf.review_assignment')).first.fetch('metadata')
    design = File.join(assignment.fetch('bf.spec_dir'), 'design.md')
    finish(step, role, {'mode'=>'manual', 'spec_dir'=>@spec, 'design_path'=>design,
                        'design_sha256'=>Digest::SHA256.file(design).hexdigest,
                        'plan_generation'=>Integer(assignment.fetch('bf.plan_generation')),
                        'unit_ids'=>@units.map { |u| u.fetch('id') }, 'verdict'=>'pass', 'findings'=>[]})
  when 'backend', 'frontend', 'fullstack', 'security', 'tester'
    root = rows('show',step.fetch('metadata').fetch('gc.root_bead_id')).first
    member = rows('show',root.fetch('metadata').fetch('gc.drain_member_id')).first.fetch('metadata')
    id = member.fetch('bf.unit_id')
    tree = member.fetch('bf.worktree')
    git = ['git','-C',tree]
    raise "unexpected unselected Hand #{id}" if @rework && id != 'second'
    raise "premature #{id}" if !@rework && id == 'second' && !@tested.include?('first')
    fields = {'worktree'=>tree, 'branch'=>member.fetch('bf.branch')}
    if role != 'tester'
      raise 'wrong specialist' unless role == member.fetch('bf.implementation_role') && role == (id == 'first' ? 'backend' : 'security')
      FileUtils.mkdir_p(File.join(tree,'src'))
      if @rework
        raise 'missing operator note' unless member['bf.rework_note'] == 'Improve the second field.'
      end
      File.write(File.join(tree,'src',id), (@rework ? "Revised #{id}" : id)+"\n")
      cmd(*git,'add','--',"src/#{id}")
      cmd(*git,'commit','-qm',"Deliver #{id}",'-m',"Bulletfarm-Unit: #{id}")
      sha = cmd(*git,'rev-parse','HEAD')
      @tips[id] = sha
      fields.merge!('unit_id'=>id,'commits'=>[{'sha'=>sha,'subject'=>"Deliver #{id}"}],
        'files'=>[{'path'=>"src/#{id}",'status'=>(@rework ? 'modified' : 'added')}],'outside_surface'=>[],
        'commands'=>[{'name'=>'test','command'=>'test -f specs/report/source.md','exit_code'=>0}],
        'acceptance'=>JSON.parse(member.fetch('bf.unit_acceptance')).map { |criterion|
          {'criterion'=>criterion,'met'=>true,'evidence'=>'Observed the assigned behavior in a focused check.',
           'commands'=>['test'],'test_ids'=>["check-#{id}"]}
        })
    else
      raise 'unrequested Tester' unless id == 'first'
      raise 'missing implementation' unless File.read(File.join(tree,'src',id)).strip == (@rework ? "Revised #{id}" : id)
      fields.merge!('head_sha'=>cmd(*git,'rev-parse','HEAD'),
        'commands'=>[{'name'=>'test','command'=>'test -f specs/report/source.md','exit_code'=>0}],
        'acceptance'=>[{'criterion'=>"Read #{id}",'test_ids'=>["read-#{id}"],'result'=>'pass','evidence'=>"Read #{id} in its checkout.",'commands'=>['test']}])
      @tested << id
    end
    finish(step,role == 'tester' ? 'tester' : 'implementer',fields)
  when 'integrator'
    raise 'integration began before the assigned crew finished' unless
      @tested == (@rework ? [] : ['first']) && @tips.keys.sort == (@rework ? ['second'] : %w[first second])
    git = ['git','-C',@tree]
    commits = []
    @units.each do |u|
      next if @rework && u.fetch('id') != 'second'
      id = u.fetch('id')
      cmd(*git,'merge','--no-ff', '-m',"Integrate #{id}\n\nBulletfarm-Unit: integrate", "bulletfarm/unit-#{@run}/#{id}")
      commits << {'sha'=>cmd(*git,'rev-parse','HEAD'),'why'=>"Integrate #{id}",'paths'=>["src/#{id}"]}
    end
    draft = File.join(@receipts,'draft.md')
    File.write(draft,"Both fields passed their focused checks.\n")
    finish(step,role,{'worktree'=>@tree,'branch'=>"bulletfarm/run-#{@run}",'base_branch'=>'main','head_sha'=>cmd(*git,'rev-parse','HEAD'),
      'units'=>@tips.map { |id,sha| {'unit_id'=>id,'commits'=>[sha]} },'integration_commits'=>commits,
      'commands'=>[{'name'=>'test','command'=>'test -f specs/report/source.md','exit_code'=>0}],
      'pr'=>{'title'=>'Report both fields','body_path'=>draft}})
  end
end

CHANGED = 'Read second as text'
settings = JSON.parse(cmd(*CLI,'dispatch','specs/report','--mode','manual','--json'))
@run = settings.fetch('run_id')
@tree = File.dirname(File.dirname(File.dirname(settings.fetch('design_path'))))
@spec = File.dirname(settings.fetch('design_path'))
@receipts = File.join(CITY,'.gc/bulletfarm/receipts',@run)
@tips, @tested = {}, []
# BF_DRIVE_RESUME_PUBLICATION=1: the forge repository is missing when the
# integrate gate publishes, so the step fails without a retry. The driver
# then fixes the setting and resumes the run, which must publish the verified
# run branch through the publication gate alone.
RESUME = ENV['BF_DRIVE_RESUME_PUBLICATION'] == '1'
SETTINGS = File.join(CITY, '.gc/bulletfarm.conf')
if RESUME
  ENV.delete('BULLETFARM_FORGE_REPO')
  cmd(*BD, 'update', @run, '--set-metadata', 'bf.forge_repo=')
end
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600
loop do
  raise 'timed out driving the native workflow' if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  run = rows('show',@run).first
  phase = run.fetch('metadata').fetch('bf.phase')
  if phase == 'awaiting_answers'
    raise 'asked twice' if @answered
    # The answer changes what the spec asks for, so the spec changes with it.
    changed = File.join(File.dirname(CITY), 'changed-source.md')
    File.write(changed, "Report includes both fields. The second one is optional.\n")
    answered = JSON.parse(cmd(*CLI,'answer',@run,'--answer','q1=Optional; reject only malformed values.','--spec',"source.md=#{changed}",'--json'))
    raise 'answer was not recorded' unless answered['state'] == 'answered' && answered['questions'].first['answer'].start_with?('Optional')
    raise 'questions.md was not committed' unless cmd('git','-C',@tree,'show',"HEAD:#{File.join(File.basename(File.dirname(@spec)), File.basename(@spec))}/questions.md").include?('Optional')
    @answered = true
  end
  if phase == 'awaiting_approval'
    raise 'manual approval created units early' unless @tips.empty?
    cmd(*CLI,'approve',@run,'--json')
  end
  if (workflow = run.fetch('metadata')['bf.build_workflow'])
    outcome = rows('show', workflow).first.fetch('metadata')['gc.outcome']
    if outcome == 'fail' && RESUME && !@resumed
      steps = rows('list', '--all', '--limit', '0', '--include-ephemeral', '--metadata-field', "gc.root_bead_id=#{workflow}")
      failed = steps.find { |r| r.fetch('metadata')['gc.kind'] == 'ralph' && r.fetch('metadata')['gc.outcome'] == 'fail' }
      halted = steps.select { |r| r.fetch('metadata')['gc.kind'].to_s.empty? && r.fetch('metadata')['gc.step_id'] == 'integrate' }
      raise "integrate did not fail on the forge setting: #{halted}" unless failed && failed.fetch('metadata')['gc.step_id'] == 'integrate' &&
        halted.size == 1 && halted.first.fetch('metadata')['gc.failure_reason'].to_s.include?('rig.fixture.repository')
      raise "a halted publication was retried: #{failed.fetch('metadata')['gc.attempt_log']}" unless
        failed.fetch('metadata')['gc.failed_attempt'].to_s == '1'
      verified = run.fetch('metadata')['bf.verified_head']
      raise 'the integrate gate recorded no verified revision' unless verified == cmd('git', '-C', @tree, 'rev-parse', 'HEAD')
      shown = JSON.parse(cmd(*CLI, 'show', @run, '--progress-only', '--json')).fetch('nextAction')
      raise "the run does not offer publication: #{shown}" unless shown.dig('resume', 'resumeStep') == 'publish' &&
        shown.dig('resume', 'spendsTokens') == false && shown.dig('failure', 'step') == 'integrate'
      cmd('git', 'config', '--file', SETTINGS, 'rig.fixture.repository', 'example-org/widgets')
      result = JSON.parse(cmd(*CLI, 'resume', @run, '--json'))
      raise "unexpected resume: #{result}" unless result['resumed'] == 'publish' && result['spends_tokens'] == false
      again = Open3.capture3(*CLI, 'resume', @run, '--json')
      raise 'a second resume started another workflow' if again[2].success?
      @resumed = true
      next
    end
    if outcome == 'fail'
      verdicts = rows('list', '--all', '--limit', '0', '--include-ephemeral',
                      '--metadata-field', "gc.root_bead_id=#{workflow}", '--metadata-field', 'gc.kind=ralph')
      raise "native build failed: #{verdicts.map { |r| r.fetch('metadata')['gc.attempt_log'] }.compact.join(' ')}"
    end
  end
  if phase == 'draft' && run['status'] == 'closed' && outcome == 'pass'
    remote = cmd('git','-C',RIG,'ls-remote','origin',"refs/heads/bulletfarm/run-#{@run}").split.first
    raise 'published a different revision' unless remote == cmd('git','-C',@tree,'rev-parse','HEAD')
    published = "HEAD:#{@spec.delete_prefix(@tree + '/')}"
    raise 'the published spec is not the changed one' unless cmd('git','-C',@tree,'show',"#{published}/source.md").include?('The second one is optional.')
    questions = cmd('git','-C',@tree,'show',"#{published}/questions.md")
    raise 'questions.md lacks an answer or its correction' unless questions.include?('reject only malformed values') && questions.include?('reject every malformed value')
    raise 'missing draft link' unless run.fetch('metadata').fetch('bf.pr_url').end_with?('/pull/10')
    if RESUME
      raise 'the draft was not published by the resumed publication' unless @resumed &&
        rows('show', workflow).first.fetch('metadata')['gc.formula_name'] == 'bulletfarm-publish'
      break
    end
    # Each publication states every criterion of the design; the rework built
    # one unit and refreshes the section on the draft that is already open.
    recorded = JSON.parse(run.fetch('metadata').fetch('bf.verification'))
    states = recorded.fetch('criteria').map { |c| [c['unit'], c['state']] }
    raise "criteria were not recorded as verified: #{states}" unless states.map(&:first).uniq == %w[first second] &&
      states.all? { |_, state| state == 'verified' }
    sent = published_description(@rework ? 'PATCH' : 'POST')
    raise 'the description does not state the published revision and its criteria' unless
      sent.include?("ran these commands on #{remote[0, 12]}") && sent.include?('- Verified: Read first (unit `first`) — by `test`')
    raise 'the refresh changed the rest of the description' if @rework && !sent.start_with?("See the linked issue.\n\n<!-- bulletfarm-verification -->\n")
    if @light
      raise 'the changed criterion was not verified by Solo in its new text' unless
        sent.include?("- Verified: #{CHANGED} (unit `second`) — by `test`: `second-text` (Solo)") && !sent.match?(/: Read second \(/)
      break
    end
    # The fake change is still open on the same branch at the published SHA.
    forge = File.join(File.dirname(CITY), 'forge-responses')
    original = File.read(File.join(forge, 'pr-created.http')).split(/\r?\n\r?\n/, 2)
    change = JSON.parse(original.fetch(1))
    change.fetch('head').merge!('ref'=>"bulletfarm/run-#{@run}", 'sha'=>remote)
    File.write(File.join(forge, 'current-pr.http'), "HTTP/2.0 200 OK\nContent-Type: application/json\n\n#{JSON.generate(change)}")
    File.open(File.join(forge, 'routes'), 'a') { |f| f.puts("GET repos/example-org/widgets/pulls/10 current-pr.http") }
    if @rework
      # The third round: one agent, with a note that changes a criterion.
      light = [*CLI,'rework',@run,'--light','--note','Show it as text.','--criterion','Read second','--becomes',CHANGED,'--json']
      result = JSON.parse(cmd(*light))
      raise 'light rework did not start' unless result['phase'] == 'implementing' && result['workflow_id'] != workflow
      raise 'retry created another workflow' unless JSON.parse(cmd(*light))['workflow_id'] == result['workflow_id']
      @light = true
      next
    end
    @rework = true
    @tested = []
    @tips = {}
    result = JSON.parse(cmd(*CLI,'rework',@run,'--note','Improve the second field.','--unit','second','--json'))
    raise 'selected rework did not start' unless result['phase'] == 'implementing' && result['workflow_id'] != workflow
    retry_result = JSON.parse(cmd(*CLI,'rework',@run,'--note','Improve the second field.','--unit','second','--json'))
    raise 'retry created another workflow' unless retry_result['workflow_id'] == result['workflow_id']
    next
  end
  ready = rows('ready','--limit','0')
  activity = false
  ready.each do |item|
    m = item.fetch('metadata', {})
    target = m['gc.routed_to'].to_s
    role = target.delete_prefix('fixture/bulletfarm.')
    if %w[architect design-reviewer backend frontend fullstack security tester integrator solo].include?(role) && m['gc.attempt']
      work(item,role)
      activity = true
    elsif target.end_with?('core.control-dispatcher') && %w[ralph workflow-finalize drain check scope-check].include?(m['gc.kind'])
      cmd(*NATIVE,'convoy','control',item.fetch('id'))
      activity = true
    end
  end
  sleep 0.2 unless activity
end
