# frozen_string_literal: true

require 'rails_helper'

# The rebuilding itself is covered in spec/lib/tasks/thumbnail_regeneration_spec.rb; it takes
# ImageMagick, which the CI image lacks.
describe Chemotion::RepositoryAPI do
  let(:reviewer) { create(:person) }
  let(:submitter) { create(:person) }
  let(:current_user) { reviewer }
  let(:reaction) { create(:reaction, creator: submitter) }
  let!(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING, published_by: submitter.id)
  end
  let(:analysis) { create(:container, container_type: 'analysis') }
  let!(:analysis_publication) do
    create(:publication, element: analysis, state: Publication::STATE_PENDING, parent: publication)
  end
  let(:result) { { counts: { rebuilt: 1, current: 2 }, rebuilt_ids: [7] } }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    allow(ThumbnailRegeneration).to receive(:regenerate_attachments).and_return(result)
  end

  def expect_rebuilt(attachments)
    expect(ThumbnailRegeneration).to have_received(:regenerate_attachments).with(attachments)
  end

  def expect_nothing_rebuilt
    expect(ThumbnailRegeneration).not_to have_received(:regenerate_attachments)
  end

  describe 'POST /api/v1/repository/thumbnails/regenerate' do
    it 'rebuilds the publication of a reaction and answers with the counts and the rebuilt ids' do
      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Reaction', id: reaction.id }

      expect(response).to have_http_status(:created)
      expect_rebuilt(ThumbnailRegeneration.publication_attachments(publication.id))
      expect(JSON.parse(response.body)).to eq('counts' => { 'rebuilt' => 1, 'current' => 2 }, 'rebuilt_ids' => [7])
    end

    it 'rebuilds the publication of a single analysis' do
      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Container', id: analysis.id }

      expect_rebuilt(ThumbnailRegeneration.publication_attachments(analysis_publication.id))
    end

    # It gets a publication of its own when the review accepts it.
    it 'rebuilds an analysis added under review through its element' do
      added = reaction.container.analyses_container.children.create!(container_type: 'analysis')

      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Container', id: added.id }

      expect(response).to have_http_status(:created)
      expect_rebuilt(ThumbnailRegeneration.container_attachments(added.self_and_descendant_ids))
    end

    it 'rebuilds a published sample' do
      sample = create(:sample)
      published = create(:publication, element: sample, state: Publication::STATE_COMPLETED)

      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Sample', id: sample.id }

      expect(response).to have_http_status(:created)
      expect_rebuilt(ThumbnailRegeneration.publication_attachments(published.id))
    end

    context 'when the user is not a reviewer' do
      let(:current_user) { submitter }

      it 'refuses' do
        post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Reaction', id: reaction.id }

        expect(response).to have_http_status(:unauthorized)
        expect_nothing_rebuilt
      end
    end

    it 'answers 404 for an element that is not published' do
      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Sample', id: create(:sample).id }

      expect(response).to have_http_status(:not_found)
      expect_nothing_rebuilt
    end

    it 'answers 404 for an analysis of an element that is not published' do
      unpublished = create(:reaction).container.analyses.first

      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Container', id: unpublished.id }

      expect(response).to have_http_status(:not_found)
      expect_nothing_rebuilt
    end

    it 'takes no other element type' do
      post '/api/v1/repository/thumbnails/regenerate', params: { type: 'Collection', id: reaction.id }

      expect(response).to have_http_status(:bad_request)
    end
  end
end
