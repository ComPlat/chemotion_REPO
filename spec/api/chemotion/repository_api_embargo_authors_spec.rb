# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::RepositoryAPI do
  let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:new_author) { create(:person) }
  let(:affiliation) { Affiliation.create!(organization: 'Ulm University', country: 'Germany') }
  let(:collection) { create(:collection, user_id: chemotion.id, label: 'SV_2026-11-25') }
  let(:sample) { create(:sample) }
  let(:submitter_blob) { { 'id' => submitter.id, 'name' => submitter.name, 'affiliationIds' => [] } }
  let!(:root) do
    create(:publication, element: sample, element_type: 'Sample', state: 'pending', published_by: submitter.id,
                         taggable_data: { 'creators' => [submitter_blob], 'author_ids' => [submitter.id],
                                          'contributors' => submitter_blob })
  end

  let(:current_user) { reviewer }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    create(:publication, element: collection, element_type: 'Collection', state: 'pending',
                         published_by: submitter.id, taggable_data: { 'label' => collection.label })
    CollectionsSample.create!(collection: collection, sample: sample)
  end

  describe 'POST /api/v1/repository/embargo/authors' do
    def post_authors(body)
      post '/api/v1/repository/embargo/authors', params: { collection_id: collection.id }.merge(body), as: :json
    end

    def data
      root.reload.taggable_data
    end

    # Anyone but a reviewer reaches the embargo endpoints only through a sync to the bundle.
    def sync(user)
      create(:sync_collections_user, user_id: user.id, collection_id: collection.id, shared_by_id: chemotion.id)
    end

    it 'leaves the contributor alone when only the author list is sent' do
      post_authors(creators: [{ id: new_author.id }])

      expect(response).to have_http_status(:created)
      expect(data['creators'].pluck('id')).to eq([new_author.id])
      expect(data['contributors']['id']).to eq(submitter.id)
    end

    it 'leaves the author list alone when only the contributor is sent' do
      post_authors(contributor: { id: submitter.id, affiliationIds: [affiliation.id] })

      expect(response).to have_http_status(:created)
      expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [affiliation.id])
      expect(data['creators'].pluck('id')).to eq([submitter.id])
    end

    it 'applies both when both are sent' do
      post_authors(creators: [{ id: new_author.id }],
                   contributor: { id: submitter.id, affiliationIds: [affiliation.id] })

      expect(data['creators'].pluck('id')).to eq([new_author.id])
      expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [affiliation.id])
    end

    it 'does not change the contributor to someone else' do
      post_authors(contributor: { id: new_author.id, affiliationIds: [affiliation.id] })

      expect(response).to have_http_status(:created)
      expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [])
      expect(response.parsed_body['kept_contributor'].pluck('id')).to eq([sample.id])
    end

    # Left behind until the next resubmit destroys it (ReviewProcess#element_submit).
    it 'skips the publication of an analysis deleted after submission' do
      analysis = create(:analysis_container)
      orphan = create(:publication, element: analysis, element_type: 'Container', parent: root, state: 'pending',
                                    taggable_data: root.taggable_data)
      analysis.destroy

      post_authors(creators: [{ id: new_author.id }])

      expect(response.parsed_body['error']).to be_nil
      expect(data['creators'].pluck('id')).to eq([new_author.id])
      expect(orphan.reload.taggable_data['creators'].pluck('id')).to eq([submitter.id])
    end

    # A deleted sample's tag went with it (Taggable, dependent: :destroy) and is not made again.
    it 'skips the publication of a sample deleted from a reaction, and makes no tag for it' do
      reaction = create(:reaction)
      CollectionsReaction.create!(collection: collection, reaction: reaction)
      reaction_root = create(:publication, element: reaction, element_type: 'Reaction', state: 'pending',
                                           published_by: submitter.id, taggable_data: root.taggable_data)
      product = create(:sample)
      orphan = create(:publication, element: product, element_type: 'Sample', parent: reaction_root,
                                    state: 'pending', taggable_data: root.taggable_data)
      product.destroy

      post_authors(creators: [{ id: new_author.id }])

      expect(reaction_root.reload.taggable_data['creators'].pluck('id')).to eq([new_author.id])
      expect(orphan.reload.taggable_data['creators'].pluck('id')).to eq([submitter.id])
      expect(ElementTag.where(taggable_type: 'Sample', taggable_id: product.id)).to be_empty
    end

    it 'refuses a request with neither' do
      post_authors({})

      expect(response).to have_http_status(:bad_request)
      expect(data['creators'].pluck('id')).to eq([submitter.id])
    end

    context 'when the user is a submitter, not a reviewer' do
      let(:current_user) { submitter }

      before { sync(submitter) }

      # A second submission in the bundle, deposited by `person`.
      def deposit(person)
        blob = { 'id' => person.id, 'name' => person.name, 'affiliationIds' => [] }
        element = create(:sample)
        CollectionsSample.create!(collection: collection, sample: element)
        create(:publication, element: element, element_type: 'Sample', state: 'pending', published_by: person.id,
                             taggable_data: { 'creators' => [blob], 'author_ids' => [person.id],
                                              'contributors' => blob })
      end

      it 'applies the affiliations of their own contributor' do
        post_authors(contributor: { id: submitter.id, affiliationIds: [affiliation.id] })

        expect(response).to have_http_status(:created)
        expect(data['contributors']).to include('id' => submitter.id, 'affiliationIds' => [affiliation.id])
      end

      it 'refuses the affiliations of another submitter' do
        other = deposit(new_author)

        post_authors(creators: [{ id: new_author.id }],
                     contributor: { id: new_author.id, affiliationIds: [affiliation.id] })

        expect(response).to have_http_status(:unauthorized)
        expect(other.reload.taggable_data['contributors']['affiliationIds']).to eq([])
        expect(data['creators'].pluck('id')).to eq([submitter.id])
      end
    end

    # Synced to the bundle, the way an embargo viewer or an anonymous account is.
    context 'when the user may only read the bundle' do
      let(:current_user) { create(:person) }

      before { sync(current_user) }

      it 'is refused' do
        post_authors(creators: [{ id: new_author.id }])

        expect(response).to have_http_status(:unauthorized)
        expect(data['creators'].pluck('id')).to eq([submitter.id])
      end
    end
  end
end
