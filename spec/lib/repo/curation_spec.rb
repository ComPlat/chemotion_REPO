# frozen_string_literal: true

require 'rails_helper'

describe Repo::Curation, :active_job do
  let(:user) { create(:person) }
  let(:reaction) { create(:reaction, creator: user) }
  let!(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING, published_by: user.id,
                         taggable_data: {}, review: { 'history' => [{ 'action' => 'reviewing' }] })
  end
  let(:client) { instance_double(Repo::CurationClient) }
  let(:finished_job) do
    {
      'job_id' => 'job-1', 'status' => 'done', 'error' => nil, 'finished_at' => '2026-10-09T14:36:08',
      'summary' => {
        'agents' => {
          'ms' => { 'status' => 'ok', 'consistent' => true, 'abstained' => false, 'reason' => 'Consistent',
                    'error' => nil, 'elapsed_s' => 2.6 },
          'nmr' => { 'status' => 'ok', 'consistent' => false, 'abstained' => false, 'reason' => 'missing integration',
                     'error' => nil, 'elapsed_s' => 81.2 },
        },
        'flagged' => ['nmr'],
        'errors' => [],
      }
    }
  end

  before do
    allow(ExternalServicesConfig).to receive(:curation_enabled?).and_return(true)
  end

  describe '.start_run' do
    it 'does nothing while curation is off' do
      allow(ExternalServicesConfig).to receive(:curation_enabled?).and_return(false)

      expect(described_class.start_run(publication, 'submission')).to be_nil
      expect(publication.reload.review).not_to have_key('curation')
    end

    it 'does nothing for a scheme-only reaction' do
      publication.update_columns(taggable_data: { 'scheme_only' => true }) # rubocop:disable Rails/SkipsModelValidations

      expect { described_class.start_run(publication, 'submission') }.not_to have_enqueued_job(CurationSubmitJob)
      expect(publication.reload.review).not_to have_key('curation')
    end

    it 'does nothing for a sample' do
      sample_pub = create(:publication, element: create(:sample, creator: user), state: 'pending', taggable_data: {})

      expect(described_class.start_run(sample_pub, 'submission')).to be_nil
    end

    it 'adds a pending run, keeps the rest of the review and queues the submit job' do
      expect { described_class.start_run(publication, 'submission') }
        .to have_enqueued_job(CurationSubmitJob).with(publication.id, 1, 1, record_id: "CRR-#{publication.id}")

      review = publication.reload.review
      expect(review['history']).to eq([{ 'action' => 'reviewing' }])
      expect(review['curation']['runs']).to match([hash_including('run' => 1, 'status' => 'pending',
                                                                  'record_id' => "CRR-#{publication.id}",
                                                                  'trigger' => 'submission')])
    end

    it 'gives every further run a record of its own' do
      described_class.start_run(publication, 'submission')
      described_class.start_run(publication, 'resubmission')

      expect(described_class.runs(publication.reload).map { |r| r['record_id'] })
        .to eq(["CRR-#{publication.id}", "CRR-#{publication.id}-r2"])
    end

    it 'never raises' do
      allow(CurationSubmitJob).to receive(:perform_later).and_raise(StandardError, 'boom')

      expect { described_class.start_run(publication, 'submission') }.not_to raise_error
      expect(publication.reload.review).not_to have_key('curation')
    end
  end

  describe '.busy?' do
    before { described_class.start_run(publication, 'submission') }

    it 'is busy while the latest run is open and young' do
      expect(described_class.busy?(publication)).to be(true)
    end

    it 'is not once the latest run has finished' do
      described_class.update_run(publication, 1, 'status' => 'done')

      expect(described_class.busy?(publication)).to be(false)
    end

    it 'is not once the latest run is older than the poll timeout' do
      described_class.update_run(publication, 1, 'queued_at' => 2.hours.ago.iso8601)

      expect(described_class.busy?(publication)).to be(false)
    end
  end

  describe '.submit and .refresh' do
    before { described_class.start_run(publication, 'submission') }

    it 'sends the record under the run record id and stores the job id' do
      allow(client).to receive(:submit_job).and_return('job-1')

      described_class.submit(publication, 1, client)

      expect(client).to have_received(:submit_job).with(hash_including('reaction_id' => "CRR-#{publication.id}"))
      expect(described_class.run(publication.reload, 1)).to include('job_id' => 'job-1', 'status' => 'queued')
    end

    it 'stores the verdicts of a finished job' do
      allow(client).to receive_messages(submit_job: 'job-1', job: finished_job, verdicts: { 'verdicts' => [] })
      described_class.submit(publication, 1, client)

      run = described_class.refresh(publication, 1, client)

      expect(run['agents'].transform_values { |a| a['verdict'] }).to eq('ms' => 'clean', 'nmr' => 'flagged')
      expect(run['agents']['nmr']).to include('reason' => 'missing integration')
      expect(described_class.run(publication.reload, 1)['status']).to eq('done')
    end

    it 'writes the review history entry of a finished run with it' do
      allow(client).to receive_messages(submit_job: 'job-1', job: finished_job, verdicts: { 'verdicts' => [] })
      described_class.submit(publication, 1, client)

      described_class.refresh(publication, 1, client)

      expect(Repo::CurationHistory.entry_for(publication.reload.review['history'], 1)).to include('type' => 'curation')
    end

    it 'writes nothing while the job is still where it was' do
      allow(client).to receive_messages(submit_job: 'job-1', job: { 'status' => 'queued' })
      described_class.submit(publication, 1, client)
      allow(described_class).to receive(:update_run)

      described_class.refresh(publication, 1, client)

      expect(described_class).not_to have_received(:update_run)
    end

    it 'shows an agent whose LLM call failed as an error' do
      failed = { 'success' => false, 'error' => 'LLM request failed: 401' }
      verdicts = [{ 'agent' => 'nmr', 'raw_output' => failed }, { 'agent' => 'ms', 'raw_output' => [{ 'ok' => true }] }]
      allow(client).to receive_messages(submit_job: 'job-1', job: finished_job, verdicts: { 'verdicts' => verdicts })
      described_class.submit(publication, 1, client)

      run = described_class.refresh(publication, 1, client)

      expect(run['agents']['nmr']['error']).to eq('LLM request failed: 401')
      expect(run['agents']['ms']['error']).to be_nil
    end

    it 'does not ask the server again about a finished run' do
      described_class.update_run(publication, 1, 'job_id' => 'job-1', 'status' => 'done')
      allow(client).to receive(:job)

      described_class.refresh(publication, 1, client)

      expect(client).not_to have_received(:job)
    end
  end

  describe '.strip' do
    let(:review) { { 'history' => [], 'curation' => { 'runs' => [] } } }

    it 'hides the results from anyone but a reviewer' do
      allow(User).to receive(:reviewer_ids).and_return([])

      expect(described_class.strip(review, user.id)).to eq('history' => [])
    end

    it 'shows them to a reviewer' do
      allow(User).to receive(:reviewer_ids).and_return([user.id])

      expect(described_class.strip(review, user.id)).to eq(review)
    end
  end
end
