# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:other) { create(:person) }
  let(:collection) { create(:collection, user_id: user.id) }
  let(:sample) { create(:sample, creator: user) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:foreign_sample) { create(:sample, creator: other) }
  let(:product) do
    create(:sample, creator: user).tap { |s| ReactionsProductSample.create!(reaction: reaction, sample: s) }
  end

  before do
    # the versions collection a submitted element may be in belongs to the system user
    User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    allow(BulkSubmittingJob).to receive(:perform_now)
    CollectionsSample.create!(collection: collection, sample: sample)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
    CollectionsSample.create!(collection: create(:collection, user_id: other.id), sample: foreign_sample)
  end

  describe 'POST /api/v1/repository/publishBulk/selection' do
    it 'resolves the checked samples and reactions of the collection' do
      post '/api/v1/repository/publishBulk/selection',
           params: { ui_state: { collection_id: collection.id,
                                 sample: { checkedIds: [sample.id, foreign_sample.id] },
                                 reaction: { checkedAll: true, uncheckedIds: [] } } }, as: :json

      expect(response).to have_http_status(:created)
      expect(JSON.parse(response.body)).to eq('samples' => [sample.id], 'reactions' => [reaction.id],
                                              'products' => {})
    end

    it 'names the reactions a selected sample is a product of' do
      post '/api/v1/repository/publishBulk/selection',
           params: { ui_state: { collection_id: collection.id, sample: { checkedIds: [product.id] } } }, as: :json

      expect(JSON.parse(response.body)['products']).to eq(product.id.to_s => [reaction.short_label])
    end
  end

  describe 'POST /api/v1/repository/publishBulk' do
    let(:elements) do
      [{ type: 'Sample', id: sample.id, analysesIds: sample.analyses.ids },
       { type: 'Reaction', id: reaction.id, analysesIds: reaction.analyses.ids, refs: [] }]
    end

    def submit(extra = {})
      post '/api/v1/repository/publishBulk',
           params: { elements: elements, embargo: 0, license: 'CC BY', addMe: true, addGroupLead: false }
             .merge(extra), as: :json
    end

    it 'answers with the submitted elements' do
      submit

      expect(response).to have_http_status(:created)
      expect(JSON.parse(response.body)['elements'].pluck('id')).to eq([sample.id, reaction.id])
    end

    it 'submits them in one job with the shared settings' do
      submit

      expect(BulkSubmittingJob).to have_received(:perform_now) do |params, author_ids, user_id|
        expect([params[:elements].pluck(:id), params[:embargo]]).to eq([[sample.id, reaction.id], 0])
        expect([author_ids, user_id]).to eq([[user.id], user.id])
      end
    end

    it 'tags the elements and tells the user once, before the job runs' do
      allow(Message).to receive(:create_msg_notification)
      tagged = []
      allow(BulkSubmittingJob).to receive(:perform_now) do
        tagged = [sample, reaction].map { |el| el.reload.tag.taggable_data['publish_pending'] }
      end
      submit

      expect(tagged).to eq([true, true])
      expect(Message).to have_received(:create_msg_notification).once
    end

    it 'refuses the whole request when one element is not the user\'s' do
      elements << { type: 'Sample', id: foreign_sample.id, analysesIds: foreign_sample.analyses.ids }
      submit

      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)['error']).to include(foreign_sample.id.to_s)
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end

    it 'refuses a reaction product, which goes with its reaction or on its own' do
      elements.pop
      elements << { type: 'Sample', id: product.id, analysesIds: product.analyses.ids }
      submit

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to include('reaction product')
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end

    it 'refuses a product of a selected reaction, which goes with it' do
      elements << { type: 'Sample', id: product.id, analysesIds: product.analyses.ids }
      submit

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to include("submitted with reaction #{reaction.short_label}")
    end

    it 'refuses a sample that is submitted with a selected reaction' do
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: sample)
      submit

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to include("submitted with reaction #{reaction.short_label}")
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end

    it 'refuses an element selected twice' do
      elements << elements.first.dup
      submit

      expect(response).to have_http_status(:bad_request)
      expect(JSON.parse(response.body)['error']).to include('selected twice')
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end

    context 'with an existing embargo bundle' do
      let(:embargoed) { create(:collection, user_id: User.chemotion_user.id, label: 'Embargoed Publications') }
      let(:bundle) { create(:collection, user_id: User.chemotion_user.id, label: 'Bundle', parent: embargoed) }

      before { allow(user).to receive(:publication_embargo_collection).and_return(embargoed) }

      it 'accepts the user\'s own bundle' do
        submit(embargo: bundle.id)

        expect(response).to have_http_status(:created)
      end

      it 'accepts a bundle the user submits to with others' do
        other_bundle = create(:collection, user_id: other.id)
        create(:publication, element: other_bundle, state: 'pending', review: { 'submitters' => [user.id] })
        submit(embargo: other_bundle.id)

        expect(response).to have_http_status(:created)
      end

      it 'refuses someone else\'s bundle' do
        submit(embargo: create(:collection, user_id: other.id).id)

        expect(response).to have_http_status(:forbidden)
        expect(BulkSubmittingJob).not_to have_received(:perform_now)
      end
    end

    it 'refuses an element without analyses' do
      elements.first[:analysesIds] = []
      submit

      expect(response).to have_http_status(:not_found)
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end

    it 'refuses a submission without authors' do
      submit(addMe: false)

      expect(response).to have_http_status(:bad_request)
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end
  end
end
