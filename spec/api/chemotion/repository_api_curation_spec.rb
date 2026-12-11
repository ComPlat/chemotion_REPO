# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI, :active_job do
  let(:reviewer) { create(:person) }
  let(:submitter) { create(:person) }
  let(:current_user) { reviewer }
  let(:reaction) { create(:reaction, creator: submitter) }
  let!(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING, published_by: submitter.id,
                         taggable_data: {}, review: {})
  end
  let(:client) { instance_double(Repo::CurationClient) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    allow(ExternalServicesConfig).to receive(:curation_enabled?).and_return(true)
    allow(Repo::CurationClient).to receive(:new).and_return(client)
    Repo::Curation.start_run(publication, 'submission')
    Repo::Curation.update_run(publication, 1, 'job_id' => 'job-1', 'status' => 'running')
  end

  describe 'GET /api/v1/repository/curation' do
    it 'checks the running job with the server and returns the runs' do
      allow(client).to receive_messages(job: { 'status' => 'done', 'summary' => { 'agents' => {}, 'flagged' => [] } },
                                        verdicts: { 'verdicts' => [] })

      get '/api/v1/repository/curation', params: { id: reaction.id }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['runs']).to match([hash_including('run' => 1, 'status' => 'done')])
    end

    it 'still answers with the stored runs while the server is down' do
      allow(client).to receive(:job).and_raise(Repo::CurationClient::Unavailable, 'refused')

      get '/api/v1/repository/curation', params: { id: reaction.id }

      expect(JSON.parse(response.body)['runs'].first['status']).to eq('running')
    end

    it 'still answers with the stored runs when the server answer cannot be read' do
      allow(client).to receive_messages(job: { 'status' => 'done', 'summary' => { 'agents' => {} } }, verdicts: [])

      get '/api/v1/repository/curation', params: { id: reaction.id }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['runs'].first['status']).to eq('running')
    end

    it 'reports curation as off for a scheme-only reaction' do
      publication.update_columns(taggable_data: { 'scheme_only' => true }) # rubocop:disable Rails/SkipsModelValidations
      allow(client).to receive(:job).and_return('status' => 'running')

      get '/api/v1/repository/curation', params: { id: reaction.id }

      expect(JSON.parse(response.body)['enabled']).to be(false)
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'refuses' do
        get '/api/v1/repository/curation', params: { id: reaction.id }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'POST /api/v1/repository/curation/rerun' do
    it 'refuses while the latest run is still open' do
      Repo::Curation.update_run(publication, 1, 'submitted_at' => Time.current.iso8601)

      expect { post '/api/v1/repository/curation/rerun', params: { id: reaction.id } }
        .not_to have_enqueued_job(CurationSubmitJob)
      expect(response).to have_http_status(:conflict)
    end

    it 'refuses a scheme-only reaction' do
      publication.update_columns(taggable_data: { 'scheme_only' => true }) # rubocop:disable Rails/SkipsModelValidations

      expect { post '/api/v1/repository/curation/rerun', params: { id: reaction.id } }
        .not_to have_enqueued_job(CurationSubmitJob)
      expect(response).to have_http_status(:bad_request)
    end

    it 'refuses once the submission has been published' do
      publication.update_columns(state: Publication::STATE_COMPLETED) # rubocop:disable Rails/SkipsModelValidations

      post '/api/v1/repository/curation/rerun', params: { id: reaction.id }

      expect(response).to have_http_status(:bad_request)
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'refuses' do
        expect { post '/api/v1/repository/curation/rerun', params: { id: reaction.id } }
          .not_to have_enqueued_job(CurationSubmitJob)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    it 'adds a run with a record of its own' do
      Repo::Curation.update_run(publication, 1, 'status' => 'done')
      expect { post '/api/v1/repository/curation/rerun', params: { id: reaction.id } }
        .to have_enqueued_job(CurationSubmitJob).with(publication.id, 2, 1, record_id: "CRR-#{publication.id}-r2")

      expect(JSON.parse(response.body)['runs'].last).to include('record_id' => "CRR-#{publication.id}-r2",
                                                                'trigger' => 'manual')
    end
  end

  describe 'GET /api/v1/repository/reaction' do
    let(:collection) { create(:collection, user: submitter) }

    before do
      User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
      CollectionsReaction.create!(collection: collection, reaction: reaction)
      publication.update_columns(review: publication.review.merge('checklist' => { 'glr' => {} }, # rubocop:disable Rails/SkipsModelValidations
                                                                  'reviewers' => [reviewer.id]))
      Repo::Curation.update_run(publication, 1, { 'status' => 'done' },
                                { 'type' => 'curation', 'run' => 1, 'comments' => {} })
    end

    def review_of_response
      get '/api/v1/repository/reaction', params: { id: reaction.id }
      expect(response).to have_http_status(:ok)
      JSON.parse(response.body).dig('reaction', 'publication', 'review')
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'leaves the curation runs and history entries out' do
        review = review_of_response
        expect(review).not_to have_key('curation')
        expect(Array(review['history']).pluck('type')).not_to include('curation')
      end

      it 'leaves out everything but the history' do
        expect(review_of_response.keys).to eq(['history'])
      end
    end

    it 'keeps them for a reviewer' do
      review = review_of_response
      expect(review.dig('curation', 'runs')).to be_present
      expect(review['history'].pluck('type')).to include('curation')
      expect(review).to include('checklist', 'reviewers')
    end
  end
end
