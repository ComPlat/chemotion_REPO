# frozen_string_literal: true

require 'rails_helper'

# The review comments - what the reviewers, the submitters and the group leaders the submitter
# named wrote to each other, kept in the publications' review blobs - are for them alone
# (Publication#review_visible_to?). Nobody else gets them on whichever endpoint reaches a
# publication: not the Anonymous account a submitter generates so that someone outside the review
# can read an embargo bundle, not a collaborator the bundle is shared with, not an embargo viewer,
# and not anyone once the bundle has been released and is open to all.
describe 'Who gets the review comments' do # rubocop:disable RSpec/DescribeClass
  let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:co_submitter) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:anonymous) { create(:anonymous) }
  let(:current_user) { anonymous }
  let(:review) do
    {
      'history' => [{ 'type' => 'reviewed', 'state' => 'pending', 'username' => reviewer.name,
                      'comment' => 'Please fix the NMR assignment',
                      'comments' => { 'Reference' => { 'comment' => 'Wrong reference' } } }],
      'reviewComments' => 'An older comment',
      'submitters' => [submitter.id, co_submitter.id],
    }
  end
  let(:bundle) { create(:collection, user: submitter, label: 'Embargo bundle') }
  let(:reaction) { create(:reaction, creator: submitter) }
  let(:sample) { create(:sample, creator: submitter) }

  def publish(element, element_type = element.class.name)
    create(:publication, element: element, element_type: element_type, state: Publication::STATE_PENDING,
                         published_by: submitter.id, review: review, taggable_data: {})
  end

  def json
    expect(response).to have_http_status(:success)
    JSON.parse(response.body)
  end

  # A product of the reaction (which also puts it in the bundle), with a publication and a review of its own
  def add_product
    create(:sample, creator: submitter).tap do |product|
      ReactionsProductSample.create!(reaction: reaction, sample: product)
      publish(product)
    end
  end

  def product_reviews(reaction_json)
    reaction_json['products'].map { |product| product.dig('publication', 'review') }
  end

  def share_bundle(user)
    create(:sync_collections_user, user_id: user.id, collection_id: bundle.id, shared_by_id: chemotion.id,
                                   reaction_detail_level: 10, sample_detail_level: 10)
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    allow(Repo::FetchHandler).to receive(:find_embargo_collection).and_return(bundle)
    publish(bundle, 'Collection')
    publish(reaction)
    publish(sample)
    CollectionsReaction.create!(collection: bundle, reaction: reaction)
    CollectionsSample.create!(collection: bundle, sample: sample)
    share_bundle(anonymous)
  end

  describe 'GET /api/v1/repository/reaction' do
    before do
      add_product
      get '/api/v1/repository/reaction', params: { id: reaction.id }
    end

    it 'leaves the review out of the reaction, of its products and of its bundle' do
      body = json
      expect(body.dig('reaction', 'publication', 'review')).to eq({})
      expect(product_reviews(body['reaction'])).to eq([{}])
      expect(body.dig('selectEmbargo', 'review')).to eq({})
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'keeps the history' do
        body = json
        expect(body.dig('reaction', 'publication', 'review', 'history')).to be_present
        expect(product_reviews(body['reaction']).first['history']).to be_present
      end
    end

    context 'when a group leader the submitter named has pre-approved it' do
      let(:review) do
        super().merge('reviewers' => [create(:person).id], 'checklist' => { 'glr' => { 'status' => true } })
      end

      it 'leaves the group leaders and their pre-approval out of the review info' do
        expect(json['review_info']).to include('leaders' => [], 'preapproved' => false)
      end
    end
  end

  describe 'GET /api/v1/repository/reaction for a user the bundle is shared with' do
    let(:current_user) { create(:person) }

    before do
      share_bundle(current_user)
      add_product
      get '/api/v1/repository/reaction', params: { id: reaction.id }
    end

    it 'leaves the review out of the reaction, of its products and of its bundle' do
      body = json
      expect(body.dig('reaction', 'publication', 'review')).to eq({})
      expect(product_reviews(body['reaction'])).to eq([{}])
      expect(body.dig('selectEmbargo', 'review')).to eq({})
    end

    context 'when the submitter named the user a group leader' do
      let(:review) { super().merge('reviewers' => [current_user.id]) }

      it 'keeps it' do
        body = json
        expect(body.dig('reaction', 'publication', 'review', 'history')).to be_present
        expect(product_reviews(body['reaction']).first['history']).to be_present
        expect(body.dig('review_info', 'leaders').pluck('id')).to eq([current_user.id])
      end
    end
  end

  describe 'GET /api/v1/repository/sample' do
    before { get '/api/v1/repository/sample', params: { id: sample.id } }

    it 'leaves the review out of the sample and of its bundle' do
      body = json
      expect(body.dig('publication', 'review')).to eq({})
      expect(body.dig('selectEmbargo', 'review')).to eq({})
    end
  end

  describe 'GET /api/v1/repository/embargo_list' do
    def bundles
      get '/api/v1/repository/embargo_list'
      json['repository']
    end

    it 'leaves the review out of the bundle' do
      expect(bundles.pluck('review')).to eq([{}])
    end

    context 'when the user is a reviewer' do
      let(:current_user) { reviewer }

      it 'keeps it' do
        expect(bundles.first['review']).to include('history', 'submitters')
      end
    end

    context 'when the user is an embargo viewer' do
      let(:current_user) { create(:person) }

      before { allow(User).to receive(:embargo_viewer_ids).and_return([current_user.id]) }

      it 'leaves the review out of the bundles' do
        expect(bundles.pluck('review')).to eq([{}])
      end
    end
  end

  describe 'GET /api/v1/public/col_list' do
    before { get '/api/v1/public/col_list', params: { collection_id: bundle.id } }

    it 'leaves the review out of the bundle' do
      expect(json.dig('embargo', 'review')).to eq({})
    end

    context 'when the user is a reviewer' do
      let(:current_user) { reviewer }

      it 'keeps it' do
        expect(json.dig('embargo', 'review', 'history')).to be_present
      end
    end
  end

  describe 'GET /api/v1/public/col_list for a released bundle' do
    before do
      bundle.publication.update_columns(state: Publication::STATE_COMPLETED) # rubocop:disable Rails/SkipsModelValidations
      get '/api/v1/public/col_list', params: { collection_id: bundle.id }
    end

    context 'when nobody is logged in' do
      let(:current_user) { nil }

      it 'leaves the review out of the bundle' do
        expect(json.dig('embargo', 'review')).to eq({})
      end
    end

    context 'when the user had no part in it' do
      let(:current_user) { create(:person) }

      it 'leaves the review out of the bundle' do
        expect(json.dig('embargo', 'review')).to eq({})
      end
    end

    context 'when the user is a co-submitter' do
      let(:current_user) { co_submitter }

      it 'keeps it' do
        expect(json.dig('embargo', 'review', 'history')).to be_present
      end
    end
  end

  describe 'POST /api/v1/repository/embargo/refresh' do
    # rebuilding the bundle's DataCite record needs authors these submissions do not have
    before { allow_any_instance_of(Publication).to receive(:refresh_embargo_metadata) } # rubocop:disable RSpec/AnyInstance

    it 'leaves the review out of the bundle' do
      post '/api/v1/repository/embargo/refresh', params: { collection_id: bundle.id }

      expect(json['review']).to eq({})
    end
  end

  describe 'GET /api/v1/reactions/:id' do
    before do
      add_product
      get "/api/v1/reactions/#{reaction.id}"
    end

    it 'leaves the review out of the reaction and of its products' do
      body = json
      expect(body.dig('reaction', 'publication', 'review')).to eq({})
      expect(product_reviews(body['reaction'])).to eq([{}])
      expect(body.dig('publication', 'review')).to eq({})
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'keeps the history' do
        body = json
        expect(body.dig('reaction', 'publication', 'review', 'history')).to be_present
        expect(product_reviews(body['reaction']).first['history']).to be_present
        expect(body.dig('publication', 'review', 'history')).to be_present
      end
    end
  end

  describe 'GET /api/v1/reactions/:id for a collaborator the bundle is shared with' do
    let(:current_user) { create(:person) }

    it 'leaves the review out of the reaction' do
      share_bundle(current_user)
      get "/api/v1/reactions/#{reaction.id}"

      body = json
      expect(body.dig('reaction', 'publication', 'review')).to eq({})
      expect(body.dig('publication', 'review')).to eq({})
    end
  end

  describe 'GET /api/v1/samples/:id' do
    before { get "/api/v1/samples/#{sample.id}" }

    it 'leaves the review out of the sample' do
      expect(json.dig('sample', 'publication', 'review')).to eq({})
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'keeps the history' do
        expect(json.dig('sample', 'publication', 'review', 'history')).to be_present
      end
    end
  end

  # The ELN's report and export fetch the checked elements of the bundle the account has open.
  describe 'the checked elements of the bundle' do
    def selection
      sync = SyncCollectionsUser.find_by(user_id: anonymous.id, collection_id: bundle.id)
      { currentCollection: { id: sync.id, is_sync_to_me: true },
        sample: { checkedIds: [sample.id] }, reaction: { checkedIds: [reaction.id] } }
    end

    def reviews(body)
      (body['samples'] + body['reactions']).map { |element| element.dig('publication', 'review') }
    end

    it 'POST /api/v1/ui_state leaves the review out of them' do
      post '/api/v1/ui_state/', params: selection, as: :json

      expect(reviews(json)).to eq([{}, {}])
    end

    it 'POST /api/v1/ui_state/load_report leaves the review out of them' do
      post '/api/v1/ui_state/load_report', params: selection, as: :json

      expect(reviews(json)).to eq([{}, {}])
    end
  end

  # The public pages of a published element hand its review to nobody, whoever reads them.
  describe 'the public pages of a published element' do
    let(:current_user) { nil }

    before do
      public_collection = create(:collection, user_id: chemotion.id, label: 'Public review fixture')
      allow(Collection).to receive_messages(public_collection: public_collection,
                                            public_collection_id: public_collection.id,
                                            scheme_only_reactions_collection: public_collection)
      [reaction, sample].each { |element| element.collections << public_collection }
      add_product
      Publication.where(element_type: %w[Reaction Sample]).update_all(state: Publication::STATE_COMPLETED) # rubocop:disable Rails/SkipsModelValidations
    end

    it 'GET /api/v1/public/dataset leaves the review out of the element' do
      dataset = sample.container.analyses_container.create_analysis_with_dataset!(name: 'NMR')
      get '/api/v1/public/dataset', params: { id: dataset.id }

      expect(json.dig('element', 'publication', 'review')).to eq({})
    end

    it 'GET /api/v1/public/reaction leaves the review out of the products' do
      get '/api/v1/public/reaction', params: { id: reaction.id }

      expect(product_reviews(json)).to eq([{}])
    end

    context 'when the user is the submitter' do
      let(:current_user) { submitter }

      it 'GET /api/v1/public/dataset leaves it out as well' do
        dataset = sample.container.analyses_container.create_analysis_with_dataset!(name: 'NMR')
        get '/api/v1/public/dataset', params: { id: dataset.id }

        expect(json.dig('element', 'publication', 'review')).to eq({})
      end
    end
  end
end
