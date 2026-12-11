# frozen_string_literal: true

require 'rails_helper'

# Everyone a bundle is shared with may open it, the Anonymous account a submitter generates for it
# among them. Changing the bundle - its accounts, its entries, the bundle itself - is for the
# reviewers and the bundle's submitters.
describe Chemotion::RepositoryAPI do
  let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:anonymous) { create(:anonymous) }
  let(:current_user) { anonymous }
  let(:bundle) { create(:collection, user: submitter, label: 'Embargo bundle') }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([])
    Collection.public_collection || create(:collection, user_id: chemotion.id, label: ENV.fetch('PUBLIC_COLL', nil))
    create(:publication, element: bundle, element_type: 'Collection', state: Publication::STATE_PENDING,
                         published_by: submitter.id, review: {}, taggable_data: {})
    [submitter, anonymous].each do |user|
      create(:sync_collections_user, user_id: user.id, collection_id: bundle.id, shared_by_id: chemotion.id)
    end
  end

  describe 'POST /api/v1/repository/embargo/account' do
    def generate_account
      post '/api/v1/repository/embargo/account', params: { collection_id: bundle.id }
    end

    it 'refuses an anonymous account' do
      expect { generate_account }.not_to change(Anonymous, :count)
      expect(response).to have_http_status(:unauthorized)
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'generates one' do
        expect { generate_account }.to change(Anonymous, :count).by(1)
      end
    end
  end

  describe 'POST /api/v1/repository/embargo/delete' do
    it 'refuses an anonymous account' do
      post '/api/v1/repository/embargo/delete', params: { collection_id: bundle.id }

      expect(response).to have_http_status(:unauthorized)
      expect(Collection.exists?(bundle.id)).to be(true)
    end
  end

  describe 'POST /api/v1/repository/embargo/cancel_release' do
    let(:bundle_pub) { bundle.publication }

    before do
      request = { Repo::EmbargoReleaseRequest::KEY => { 'requested_by' => submitter.id } }
      bundle_pub.update!(taggable_data: request)
    end

    def cancel_release
      post '/api/v1/repository/embargo/cancel_release', params: { collection_id: bundle.id }
    end

    it 'refuses an anonymous account' do
      cancel_release

      expect(response).to have_http_status(:unauthorized)
      expect(bundle_pub.reload.taggable_data).to have_key(Repo::EmbargoReleaseRequest::KEY)
    end

    context 'when the user shares the bundle but did not submit it' do
      let(:current_user) { create(:person) }

      before do
        create(:sync_collections_user, user_id: current_user.id, collection_id: bundle.id, shared_by_id: chemotion.id)
      end

      it 'refuses' do
        cancel_release

        expect(response).to have_http_status(:unauthorized)
        expect(bundle_pub.reload.taggable_data).to have_key(Repo::EmbargoReleaseRequest::KEY)
      end
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'cancels the scheduled release' do
        cancel_release

        expect(response.parsed_body['message']).to include('cancelled')
        expect(bundle_pub.reload.taggable_data).not_to have_key(Repo::EmbargoReleaseRequest::KEY)
      end
    end
  end

  describe 'POST /api/v1/repository/embargo/move' do
    let(:sample) { create(:sample) }

    before { CollectionsSample.create!(collection: bundle, sample: sample) }

    it 'refuses an anonymous account' do
      post '/api/v1/repository/embargo/move',
           params: { collection_id: bundle.id, new_embargo: 0, element: { type: 'Sample', id: sample.id } }

      expect(response).to have_http_status(:unauthorized)
      expect(bundle.samples.reload).to include(sample)
    end
  end
end
