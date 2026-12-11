# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::SearchAPI do
  let(:params) do
    {
      selection: {
        elementType: :structure,
        molfile: Rails.root.join('spec/fixtures/mof_v3000_1.mol').read,
        search_type: 'sub',
        search_by_method: :structure,
        structure_search: true,
      },
      collection_id: Collection.public_collection_id,
      page: 1,
      per_page: 15,
    }
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(nil) # rubocop:disable RSpec/AnyInstance
  end

  %w[structure advanced by_ids].each do |endpoint|
    it "rejects a guest on /search/#{endpoint} with 401 instead of crashing" do
      post "/api/v1/search/#{endpoint}", params: params, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe '/search/all' do
    let(:public_collection) { create(:collection, label: 'Public') }
    let(:sample) { create(:sample, name: 'GuestSearchSample') }
    let(:params) do
      {
        selection: { elementType: :all, name: 'GuestSearchSample', search_by_method: :sample_name },
        collection_id: public_collection.id,
        is_public: is_public,
      }
    end

    before do
      allow(Collection).to receive(:public_collection_id).and_return(public_collection.id)
      CollectionsSample.create!(sample: sample, collection: public_collection)
      post '/api/v1/search/all', params: params, as: :json
    end

    context 'without is_public (MyDB serialization)' do
      let(:is_public) { false }

      it 'rejects a guest with 401 instead of crashing' do
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with is_public (the Repository search)' do
      let(:is_public) { true }

      it 'still serves a guest' do
        expect(response).to have_http_status(:created)
      end
    end
  end
end
