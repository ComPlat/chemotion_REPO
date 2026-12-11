# frozen_string_literal: true

require 'rails_helper'

# GET /public/col_element serves an element of a bundle: of a released one to anyone, of one under
# review to its reviewers and its submitters. The bundle grants that, so it serves only the bundle's
# own elements - not another submission still under review, named by its id.
describe Chemotion::PublicRepoAPI do
  let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:co_submitter) { create(:person) }
  let(:current_user) { nil }
  let(:bundle_state) { Publication::STATE_COMPLETED }
  let(:bundle) { create(:collection, user: chemotion, label: 'Embargo bundle') }
  let(:in_bundle) { create(:reaction) }
  let(:under_review) { create(:reaction) }

  def fetch(element, type = element.class.name)
    get '/api/v1/public/col_element', params: { collection_id: bundle.id, el_type: type, el_id: element.id }
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([])
    create(:publication, element: bundle, element_type: 'Collection', state: bundle_state,
                         published_by: create(:person).id, review: { 'submitters' => [co_submitter.id] })
    CollectionsReaction.create!(collection: bundle, reaction: in_bundle)
    create(:publication, element: in_bundle, element_type: 'Reaction', state: bundle_state,
                         review: { 'history' => [] })
    create(:publication, element: under_review, element_type: 'Reaction', state: Publication::STATE_PENDING,
                         review: { 'history' => [] })
  end

  it 'serves a reaction of the bundle' do
    fetch(in_bundle)

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)['id']).to eq(in_bundle.id)
  end

  it 'refuses a reaction outside the bundle' do
    fetch(under_review)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(under_review.name)
  end

  it 'refuses a sample outside the bundle' do
    fetch(create(:sample))

    expect(response).to have_http_status(:not_found)
  end

  context 'when the bundle is under review' do
    let(:bundle_state) { Publication::STATE_PENDING }
    let(:current_user) { co_submitter }

    it 'serves a co-submitter a reaction of the bundle' do
      fetch(in_bundle)

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['id']).to eq(in_bundle.id)
    end

    context 'when the user had no part in it' do
      let(:current_user) { create(:person) }

      it 'refuses them' do
        fetch(in_bundle)

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
