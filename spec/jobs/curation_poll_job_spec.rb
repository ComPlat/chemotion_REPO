# frozen_string_literal: true

require 'rails_helper'

describe CurationPollJob, :active_job do
  let(:user) { create(:person) }
  let(:publication) do
    create(:publication, element: create(:reaction, creator: user), state: Publication::STATE_PENDING,
                         published_by: user.id, taggable_data: {}, review: {})
  end
  let(:client) { instance_double(Repo::CurationClient) }

  before do
    allow(ExternalServicesConfig).to receive(:curation_enabled?).and_return(true)
    allow(Repo::CurationClient).to receive(:new).and_return(client)
    Repo::Curation.start_run(publication, 'submission')
    Repo::Curation.update_run(publication, 1, 'job_id' => 'job-1', 'status' => 'queued',
                                              'submitted_at' => Time.current.iso8601)
  end

  it 'polls again while the job is running' do
    allow(client).to receive(:job).and_return('status' => 'running', 'summary' => nil)

    expect { described_class.perform_now(publication.id, 1, 1) }
      .to have_enqueued_job(described_class).with(publication.id, 1, 2, record_id: "CRR-#{publication.id}")
    expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('running')
  end

  it 'stops once the job is done' do
    allow(client).to receive_messages(job: { 'status' => 'done', 'summary' => { 'agents' => {} } }, verdicts: {})

    expect { described_class.perform_now(publication.id, 1, 1) }.not_to have_enqueued_job(described_class)
    expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('done')
  end

  it 'keeps polling while the server is unreachable' do
    allow(client).to receive(:job).and_raise(Repo::CurationClient::Unavailable, 'refused')

    expect { described_class.perform_now(publication.id, 1, 3) }
      .to have_enqueued_job(described_class).with(publication.id, 1, 4, record_id: "CRR-#{publication.id}")
  end

  it 'gives up after the poll timeout' do
    Repo::Curation.update_run(publication, 1, 'submitted_at' => 2.hours.ago.iso8601)
    allow(client).to receive(:job).and_return('status' => 'running')

    expect { described_class.perform_now(publication.id, 1, 9) }.not_to have_enqueued_job(described_class)
    expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('timeout')
  end

  it 'gives up on a run without a job instead of polling it forever' do
    Repo::Curation.update_run(publication, 1, 'job_id' => nil, 'status' => 'pending')

    expect { described_class.perform_now(publication.id, 1, 1) }.not_to have_enqueued_job(described_class)
    expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('error')
  end

  it 'gives up on a run without submitted_at instead of polling it forever' do
    Repo::Curation.update_run(publication, 1, 'submitted_at' => nil)
    allow(client).to receive(:job).and_return('status' => 'running')

    expect { described_class.perform_now(publication.id, 1, 1) }.not_to have_enqueued_job(described_class)
    expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('timeout')
  end

  context 'when curation has been switched off since' do
    before { allow(ExternalServicesConfig).to receive(:curation_enabled?).and_return(false) }

    it 'marks the polled run as disabled' do
      expect { described_class.perform_now(publication.id, 1, 1) }.not_to have_enqueued_job(described_class)
      expect(Repo::Curation.run(publication.reload, 1)).to include('status' => 'error', 'error' => 'curation disabled')
    end

    it 'leaves a run alone that has finished meanwhile' do
      Repo::Curation.update_run(publication, 1, 'status' => 'done')

      described_class.perform_now(publication.id, 1, 1)

      expect(Repo::Curation.run(publication.reload, 1)['status']).to eq('done')
    end

    it 'marks the queued run as disabled instead of sending it' do
      Repo::Curation.update_run(publication, 1, 'job_id' => nil, 'status' => 'pending')
      allow(client).to receive(:submit_job)

      CurationSubmitJob.perform_now(publication.id, 1, 1)

      expect(client).not_to have_received(:submit_job)
      expect(Repo::Curation.run(publication.reload, 1)).to include('status' => 'error', 'error' => 'curation disabled')
    end
  end

  it 'gets the record id from the submit job' do
    Repo::Curation.start_run(publication, 'manual')
    allow(client).to receive(:submit_job).and_return('job-2')

    expect { CurationSubmitJob.perform_now(publication.id, 2, 1, record_id: "CRR-#{publication.id}-r2") }
      .to have_enqueued_job(described_class).with(publication.id, 2, 1, record_id: "CRR-#{publication.id}-r2")
  end
end
