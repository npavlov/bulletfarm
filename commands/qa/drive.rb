# Exercise a documented local HTTP interaction. The isolated preview, pinned
# run identity and an observed response bind each evidence reference.
require 'digest'
require 'json'
require 'net/http'
require 'securerandom'
require 'uri'
require_relative '../env/preview'

class QAInteraction
  METHODS = {'GET'=>Net::HTTP::Get, 'HEAD'=>Net::HTTP::Head, 'POST'=>Net::HTTP::Post,
             'PUT'=>Net::HTTP::Put, 'PATCH'=>Net::HTTP::Patch, 'DELETE'=>Net::HTTP::Delete}.freeze

  def self.run(city, rig, qa, scenario_id, bead_id, attempt, method, path, body)
    raise 'expected a QA run id' unless /\A[a-z0-9][a-z0-9-]*\z/.match?(qa) && /\A[A-Za-z0-9][A-Za-z0-9_-]*\z/.match?(rig)
    raise 'expected scenario, iteration and attempt' unless scenario_id.match?(/\A[a-z0-9][a-z0-9-]{0,79}\z/) &&
      bead_id.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/) && attempt.match?(/\A[1-9][0-9]*\z/)
    dir = File.join(city, '.gc/bulletfarm/receipts', qa)
    raise 'expected a validated Manual QA plan' unless File.file?(File.join(dir, 'criteria.json')) && File.file?(File.join(dir, 'plan.json'))
    planned = JSON.parse(File.binread(File.join(dir, 'plan.json'))).fetch('scenarios').find { |s| s['id'] == scenario_id }
    uri = URI.parse(path)
    action = "#{method} #{path}"
    raise 'HTTP interaction does not match its planned scenario and action' unless planned && planned['driver'] == 'http' && planned['action'] == action
    preview = Preview.new(city, rig, qa).status
    raise 'QA preview is not running' unless preview['state'] == 'running'
    origin = URI.parse(preview.fetch('url'))
    raise 'QA requires a loopback HTTP origin' unless %w[http https].include?(origin.scheme) &&
      %w[127.0.0.1 localhost ::1].include?(origin.hostname) && !origin.userinfo
    raise 'supply a path on the assigned preview' unless path.start_with?('/') && !path.start_with?('//') &&
      !uri.host && !uri.scheme && !uri.fragment && !path.include?('\\')
    request = METHODS.fetch(method) { raise 'unsupported HTTP method' }.new(path)
    if body
      raise 'expected JSON for POST, PUT or PATCH' unless %w[POST PUT PATCH].include?(method)
      JSON.parse(body)
      request.content_type = 'application/json'
      request.body = body
    end
    # No inherited proxy and no redirect following: only contact this preview.
    client = Net::HTTP.new(origin.hostname == 'localhost' ? '127.0.0.1' : origin.hostname, origin.port, nil)
    client.use_ssl = origin.scheme == 'https'
    client.open_timeout = 5
    client.read_timeout = 10
    digest = Digest::SHA256.new
    sample = ''.b
    result = nil
    client.request(request) do |reply|
      reply.read_body do |chunk|
        digest.update(chunk)
        sample << chunk.byteslice(0, [8192 - sample.bytesize, 0].max)
      end
      result = {'id'=>SecureRandom.hex(12), 'kind'=>'http', 'scenario_id'=>scenario_id, 'bead_id'=>bead_id, 'attempt'=>Integer(attempt),
                'action'=>action, 'method'=>method, 'path'=>path, 'status'=>reply.code.to_i, 'bodySha256'=>digest.hexdigest}
    end
    File.open(File.join(dir, 'interactions.jsonl'), 'a', 0600) do |log|
      log.flock(File::LOCK_EX)
      log.puts(JSON.generate(result))
    end
    # Response content is for the agent. Only the method, path, status and
    # digest are retained with evidence. Query parameters may contain secrets.
    result.merge('body'=>sample.force_encoding('UTF-8').scrub)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    city, rig, run, scenario, bead, attempt, method, path, json = ARGV
    raise 'expected CITY RIG QA_RUN SCENARIO BEAD ATTEMPT METHOD /path [--json-body]' unless [8,9].include?(ARGV.size) && [nil,'--json-body'].include?(json)
    body = STDIN.read(65_537) if json
    raise 'request body exceeds 64 KiB' if body && body.bytesize > 65_536
    puts JSON.generate(QAInteraction.run(city, rig, run, scenario, bead, attempt, method, path, body))
  rescue StandardError => e
    warn "QA interaction: #{e.message}"
    exit 1
  end
end
