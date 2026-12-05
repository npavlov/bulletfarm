# Record an observation made through Playwright MCP on the assigned preview.
# The agent supplies only concise evidence after the actual browser operation.
require 'digest'
require 'fileutils'
require 'json'
require 'securerandom'
require 'tempfile'
require_relative '../env/preview'

class QABrowserObservation
  def self.run(city, rig, qa, scenario_id, bead_id, attempt, action, observation, screenshot)
    raise 'expected a QA run id' unless /\A[a-z0-9][a-z0-9-]*\z/.match?(qa) && /\A[A-Za-z0-9][A-Za-z0-9_-]*\z/.match?(rig)
    raise 'expected scenario, iteration and attempt' unless scenario_id.match?(/\A[a-z0-9][a-z0-9-]{0,79}\z/) &&
      bead_id.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/) && attempt.match?(/\A[1-9][0-9]*\z/)
    dir = File.join(city, '.gc/bulletfarm/receipts', qa)
    raise 'expected active Manual QA' unless File.file?(File.join(dir, 'criteria.json')) && File.file?(File.join(dir, 'plan.json'))
    planned = JSON.parse(File.binread(File.join(dir, 'plan.json'))).fetch('scenarios').find { |s| s['id'] == scenario_id }
    raise 'browser interaction does not match its planned scenario and action' unless planned && planned['driver'] == 'browser' && planned['action'] == action
    preview = Preview.new(city, rig, qa).status
    raise 'QA preview is not running' unless preview['state'] == 'running'
    raise 'action and observation are required' unless [action, observation].all? { |s| s && s.match?(/\S/) && s.bytesize <= 8192 }
    id = SecureRandom.hex(12)
    result = {'id'=>id, 'kind'=>'browser', 'scenario_id'=>scenario_id, 'bead_id'=>bead_id, 'attempt'=>Integer(attempt),
              'action'=>action, 'observation'=>observation, 'observation_source'=>'agent-attestation', 'origin'=>preview.fetch('url')}
    if screenshot
      raise 'screenshot must be a regular non-symlink file' unless File.file?(screenshot) && !File.symlink?(screenshot)
      extension = File.extname(screenshot).downcase
      raise 'screenshot must be PNG or JPEG' unless %w[.png .jpg .jpeg].include?(extension)
      raise 'screenshot exceeds 8 MiB' if File.size(screenshot) > 8 * 1024 * 1024
      evidence = File.join(dir, 'evidence')
      FileUtils.mkdir_p(evidence, mode: 0700)
      name = id + extension
      Tempfile.create('browser', evidence) do |tmp|
        tmp.binmode
        File.open(screenshot, 'rb') { |input| IO.copy_stream(input, tmp) }
        tmp.flush
        tmp.chmod(0600)
        File.rename(tmp.path, File.join(evidence, name))
      end
      result['screenshot'] = {'path'=>File.join('evidence', name), 'sha256'=>Digest::SHA256.file(File.join(evidence, name)).hexdigest,
                              'source'=>'playwright-mcp-artifact'}
    end
    File.open(File.join(dir, 'interactions.jsonl'), 'a', 0600) do |log|
      log.flock(File::LOCK_EX)
      log.puts(JSON.generate(result))
    end
    result
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, run, scenario, bead, attempt, action, observation, screenshot = ARGV
    raise 'expected CITY RIG QA_RUN SCENARIO BEAD ATTEMPT ACTION OBSERVATION [SCREENSHOT]' unless [8, 9].include?(ARGV.size)
    puts JSON.generate(QABrowserObservation.run(city, rig, run, scenario, bead, attempt, action, observation, screenshot))
  rescue StandardError => e
    warn "QA browser observation: #{e.message}"
    exit 1
  end
end
