# frozen_string_literal: true

require 'faraday'

module Repo
  # HTTP client for the data curation server (see its /docs).
  class CurationClient
    class Error < StandardError; end
    # The server is busy, failing for the moment or unreachable: worth trying again later.
    class Unavailable < Error; end

    TRANSIENT = [408, 429].freeze

    def initialize(base_url: ExternalServicesConfig.curation_base_url,
                   api_key: ExternalServicesConfig.curation_api_key,
                   timeout: ExternalServicesConfig.curation_timeout)
      # relative request paths below, so a path in base_url is kept
      @conn = Faraday.new(url: "#{base_url.to_s.chomp('/')}/", request: { timeout: timeout, open_timeout: 10 }) do |f|
        f.headers['X-API-Key'] = api_key.to_s
        f.headers['Content-Type'] = 'application/json'
        f.headers['Accept'] = 'application/json'
      end
    end

    # POST /v1/jobs: queues the record, returns the job_id
    def submit_job(record)
      body = call(:post, 'v1/jobs', { record: record }.to_json, expect: 202)
      body['job_id'] || raise(Error, "no job_id in response: #{body}")
    end

    # GET /v1/jobs/:id: status queued|running|done|failed, summary once done
    def job(job_id)
      call(:get, "v1/jobs/#{job_id}", nil, expect: 200)
    end

    # GET /v1/records/:id/verdicts: the latest verdict per agent, with the
    # agent's raw output, which is where a failed LLM call shows
    def verdicts(record_id)
      call(:get, "v1/records/#{ERB::Util.url_encode(record_id)}/verdicts?include_raw=true", nil, expect: 200)
    end

    private

    def call(method, path, payload, expect:)
      resp = @conn.public_send(method, path, payload)
      body = parse(resp.body)
      raise Unavailable, "HTTP #{resp.status}: #{body}" if resp.status >= 500 || TRANSIENT.include?(resp.status)
      raise Error, "HTTP #{resp.status}: #{body}" unless resp.status == expect

      body
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Unavailable, e.message
    end

    def parse(raw)
      JSON.parse(raw.to_s)
    rescue JSON::ParserError
      { 'raw' => raw.to_s[0, 500] }
    end
  end
end
