# frozen_string_literal: true

require 'rails_helper'

# The reviewer's public comment on an element and a compound's X-Vial number are set by the
# reviewers. Reading the element - as its submitter, or as the anonymous account of its bundle -
# does not let anyone else change them.
describe Chemotion::RepositoryAPI do
  let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
  let(:submitter) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:anonymous) { create(:anonymous) }
  let(:current_user) { submitter }
  let(:bundle) { create(:collection, user: submitter, label: 'Embargo bundle') }
  let(:sample) { create(:sample, creator: submitter) }
  let(:publication) do
    create(:publication, element: sample, element_type: 'Sample', state: Publication::STATE_PENDING,
                         published_by: submitter.id, review: { 'info' => { 'comment' => 'As reviewed' } },
                         taggable_data: {})
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(current_user) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([reviewer.id])
    CollectionsSample.create!(collection: bundle, sample: sample)
    create(:sync_collections_user, user_id: anonymous.id, collection_id: bundle.id, shared_by_id: chemotion.id,
                                   sample_detail_level: 10)
    publication
  end

  describe 'POST /api/v1/repository/comment/reviewer' do
    def comment
      post '/api/v1/repository/comment/reviewer',
           params: { id: sample.id, type: 'Sample', pageId: sample.molecule_id, comment: 'Changed' }
    end

    it 'refuses the submitter' do
      comment

      expect(response).to have_http_status(:unauthorized)
      expect(publication.reload.review.dig('info', 'comment')).to eq('As reviewed')
    end

    context 'when the user is the anonymous account of the bundle' do
      let(:current_user) { anonymous }

      it 'refuses it' do
        comment

        expect(response).to have_http_status(:unauthorized)
        expect(publication.reload.review.dig('info', 'comment')).to eq('As reviewed')
      end
    end

    context 'when the user is a reviewer' do
      let(:current_user) { reviewer }

      it 'sets the comment' do
        comment

        expect(response).to have_http_status(:success)
        expect(publication.reload.review.dig('info', 'comment')).to eq('Changed')
      end
    end
  end

  describe 'POST /api/v1/repository/compound/update' do
    def set_xvial
      post '/api/v1/repository/compound/update', params: { id: sample.id, data: 'X12345', xcomp: 'X' }
    end

    def xvial
      sample.tag.reload.taggable_data&.dig('xvial', 'num')
    end

    it 'refuses the submitter' do
      set_xvial

      expect(response).to have_http_status(:unauthorized)
      expect(xvial).to be_nil
    end

    context 'when the user is the anonymous account of the bundle' do
      let(:current_user) { anonymous }

      it 'refuses it' do
        set_xvial

        expect(response).to have_http_status(:unauthorized)
        expect(xvial).to be_nil
      end
    end

    context 'when the user is a reviewer' do
      let(:current_user) { reviewer }

      it 'sets the number' do
        set_xvial

        expect(response).to have_http_status(:success)
        expect(xvial).to eq('X12345')
      end
    end
  end
end
