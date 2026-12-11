# frozen_string_literal: true

require 'rails_helper'

describe Repo::CurationClient do
  let(:client) { described_class.new(base_url: 'http://curation.test', api_key: 'key', timeout: 5) }

  it 'posts the record with the api key and returns the job id' do
    stub = stub_request(:post, 'http://curation.test/v1/jobs')
           .with(headers: { 'X-API-Key' => 'key' }, body: { record: { reaction_id: 'CRR-1' } }.to_json)
           .to_return(status: 202, body: { job_id: 'job-1', status: 'queued' }.to_json)

    expect(client.submit_job(reaction_id: 'CRR-1')).to eq('job-1')
    expect(stub).to have_been_requested
  end

  [500, 503, 429, 408].each do |status|
    it "treats HTTP #{status} as unavailable" do
      stub_request(:post, 'http://curation.test/v1/jobs').to_return(status: status, body: '{}')

      expect { client.submit_job(reaction_id: 'CRR-1') }.to raise_error(Repo::CurationClient::Unavailable)
    end
  end

  it 'keeps the path of the base url' do
    stub_request(:get, 'http://curation.test/curation/v1/jobs/x').to_return(status: 200, body: '{"status":"done"}')

    expect(described_class.new(base_url: 'http://curation.test/curation/', api_key: 'key').job('x'))
      .to eq('status' => 'done')
  end

  it 'raises on a rejected request' do
    stub_request(:get, 'http://curation.test/v1/jobs/x').to_return(status: 401, body: '{"detail":"bad key"}')

    expect { client.job('x') }.to raise_error(Repo::CurationClient::Error, /401/)
  end

  it 'asks for the verdicts with the raw agent output' do
    stub = stub_request(:get, 'http://curation.test/v1/records/DEV-CRR-1-r2/verdicts?include_raw=true')
           .to_return(status: 200, body: { verdicts: [] }.to_json)

    expect(client.verdicts('DEV-CRR-1-r2')).to eq('verdicts' => [])
    expect(stub).to have_been_requested
  end
end
