# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI do
  # The system user that owns the published collections.
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:author) { create(:person) }
  let(:public_collection) { create(:collection, user_id: chemotion.id, label: 'Public') }
  let(:scheme_only_collection) { create(:collection, user_id: chemotion.id, label: 'Scheme-only reactions') }
  let(:reaction) { create(:reaction, created_by: author.id) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(author) # rubocop:disable RSpec/AnyInstance
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true',
                                     'PUBLIC_COLL_ID' => public_collection.id.to_s,
                                     'SCHEME_ONLY_REACTIONS_COLL_ID' => scheme_only_collection.id.to_s))
    allow(VersioningJob).to receive(:perform_now)
  end

  def request_version(scheme_only:)
    post '/api/v1/repository/create_new_version',
         params: { id: reaction.id, type: 'reactions', schemeOnly: scheme_only }, as: :json
  end

  describe 'POST /api/v1/repository/create_new_version for a reaction' do
    it 'finds a full reaction in the public collection' do
      CollectionsReaction.create!(collection: public_collection, reaction: reaction)

      request_version(scheme_only: false)

      expect(response).to have_http_status(:created)
      expect(VersioningJob).to have_received(:perform_now)
        .with('reactions', reaction, nil, nil, nil, author, false)
    end

    it 'finds a scheme-only reaction in the scheme-only collection' do
      CollectionsReaction.create!(collection: scheme_only_collection, reaction: reaction)

      request_version(scheme_only: true)

      expect(response).to have_http_status(:created)
      expect(VersioningJob).to have_received(:perform_now)
        .with('reactions', reaction, nil, nil, nil, author, true)
    end

    it 'does not take a scheme-only reaction for a full one' do
      CollectionsReaction.create!(collection: scheme_only_collection, reaction: reaction)

      request_version(scheme_only: false)

      expect(response).to have_http_status(:unauthorized)
      expect(VersioningJob).not_to have_received(:perform_now)
    end
  end
end
