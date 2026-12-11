# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI do
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:reviewer) { create(:person) }
  # Synced to the bundle, the way an embargo viewer or an anonymous account is.
  let(:viewer) { create(:person) }
  let(:collection) { create(:collection, user_id: chemotion.id, label: 'SV_2026-09-11') }
  let(:sample) { create(:sample) }
  let(:paper) { Literature.create!(title: 'The paper', doi: '10.1000/paper') }
  let(:current_user) { reviewer }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    create(:publication, element: collection, element_type: 'Collection', state: 'pending',
                         published_by: submitter.id, taggable_data: { 'label' => collection.label })
    create(:publication, element: sample, element_type: 'Sample', state: 'pending', published_by: submitter.id)
    CollectionsSample.create!(collection: collection, sample: sample)
    [submitter, viewer].each do |user|
      create(:sync_collections_user, user_id: user.id, collection_id: collection.id, shared_by_id: chemotion.id)
    end
  end

  def cited?
    Literal.exists?(element: sample, literature: paper)
  end

  describe 'GET /api/v1/repository/embargo/references' do
    let(:current_user) { viewer }

    it 'lists the references to anyone who may read the bundle' do
      Literal.create!(literature: paper, element: sample, user: submitter, litype: 'citedOwn', category: 'detail')

      get '/api/v1/repository/embargo/references', params: { collection_id: collection.id }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['references'].pluck('id')).to eq([paper.id])
    end
  end

  describe 'POST /api/v1/repository/embargo/references' do
    let(:params) { { collection_id: collection.id, ref: { id: paper.id, litype: 'citedOwn' } } }

    it 'puts the reference on the submissions' do
      post '/api/v1/repository/embargo/references', params: params, as: :json

      expect(response).to have_http_status(:created)
      expect(cited?).to be(true)
    end

    context 'when the user is a submitter of the bundle' do
      let(:current_user) { submitter }

      it 'is allowed' do
        post '/api/v1/repository/embargo/references', params: params, as: :json

        expect(cited?).to be(true)
      end
    end

    context 'when the user may only read the bundle' do
      let(:current_user) { viewer }

      it 'is refused' do
        post '/api/v1/repository/embargo/references', params: params, as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(cited?).to be(false)
      end
    end

    it 'refuses a citation type DataCite has no relation for' do
      post '/api/v1/repository/embargo/references',
           params: params.deep_merge(ref: { litype: 'uncategorized' }), as: :json

      expect(response).to have_http_status(:bad_request)
    end
  end

  describe 'DELETE /api/v1/repository/embargo/references' do
    let(:params) { { collection_id: collection.id, literature_id: paper.id } }

    before do
      Literal.create!(literature: paper, element: sample, user: submitter, litype: 'citedOwn', category: 'detail')
    end

    it 'removes the reference from the submissions' do
      delete '/api/v1/repository/embargo/references', params: params

      expect(response).to have_http_status(:ok)
      expect(cited?).to be(false)
    end

    context 'when the user may only read the bundle' do
      let(:current_user) { viewer }

      it 'is refused' do
        delete '/api/v1/repository/embargo/references', params: params

        expect(response).to have_http_status(:unauthorized)
        expect(cited?).to be(true)
      end
    end
  end
end
