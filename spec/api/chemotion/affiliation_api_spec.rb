# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::AffiliationAPI do
  let(:user) { create(:person) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user)
    allow(RorApiClient).to receive(:search_organization).and_return(nil)
  end

  describe 'POST /api/v1/affiliations/' do
    it 'creates a user affiliation' do
      expect do
        post '/api/v1/affiliations/', params: { organization: 'KIT', department: 'IBCS' }
      end.to change(UserAffiliation, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(user.user_affiliations.last.affiliation.organization).to eq 'KIT'
    end
  end

  describe 'PUT /api/v1/affiliations/:id' do
    let!(:user_affiliation) do
      affiliation = Affiliation.create!(organization: 'KIT', department: 'old')
      UserAffiliation.create!(user: user, affiliation: affiliation)
    end

    it 'updates the department on the existing affiliation' do
      put "/api/v1/affiliations/#{user_affiliation.id}", params: { organization: 'KIT', department: 'new' }

      expect(response).to have_http_status(:ok)
      expect(user_affiliation.reload.department).to eq 'new'
    end
  end
end
