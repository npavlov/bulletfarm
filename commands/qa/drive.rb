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

  def self.run(city, rig, qa, method, path, body)
    raise 'expected a QA run id' unless /\A[a-z0-9][a-z0-9-]*\z/.match?(qa) && /\A[A-Za-z0-9][A-Za-z0-9_-]*\z/.match?(rig)
    dir = File.join(city, '.gc/bulletfarm/receipts', qa)
    raise 'expected active Manual QA' unless File.file?(File.join(dir, 'criteria.json'))
    preview = Preview.new(city, rig, qa).status
    raise 'QA preview is not running' unless preview['state'] == 'running'
    origin = URI.parse(preview.fetch('url'))
    raise 'QA requires a loopback HTTP origin' unless %w[http https].include?(origin.scheme) &&
      %w[127.0.0.1 localhost ::1].include?(origin.hostname) && !origin.userinfo
    uri = URI.parse(path)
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
      result = {'id'=>SecureRandom.hex(12), 'method'=>method, 'path'=>uri.path, 'status'=>reply.code.to_i,
                'bodySha256'=>digest.hexdigest}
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
    city, rig, run, method, path, json = ARGV
    raise 'expected CITY RIG QA_RUN METHOD /path [--json-body]' unless [5,6].include?(ARGV.size) && [nil,'--json-body'].include?(json)
    body = STDIN.read(65_537) if json
    raise 'request body exceeds 64 KiB' if body && body.bytesize > 65_536
    puts JSON.generate(QAInteraction.run(city, rig, run, method, path, body))
  rescue StandardError => e
    warn "QA interaction: #{e.message}"
    exit 1
  end
end
