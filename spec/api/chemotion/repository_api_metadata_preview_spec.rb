# frozen_string_literal: true

require 'rails_helper'

# The metadata preview of a submission is the DataCite XML of each of its publications, not the
# publications themselves.
describe Chemotion::RepositoryAPI do
  let(:submitter) { create(:person) }
  let(:sample) { create(:sample, creator: submitter) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(submitter) # rubocop:disable RSpec/AnyInstance
    allow(User).to receive(:reviewer_ids).and_return([])
    # building the real XML needs a full submission; the response's shape is what is under test
    allow_any_instance_of(Publication).to receive(:datacite_metadata_xml).and_return('<resource/>') # rubocop:disable RSpec/AnyInstance
    create(:publication, element: sample, element_type: 'Sample', state: Publication::STATE_PENDING,
                         published_by: submitter.id, review: { 'history' => [{ 'comment' => 'Fix the yield' }] })
  end

  describe 'POST /api/v1/repository/metadata/preview' do
    it 'returns the metadata of each publication' do
      post '/api/v1/repository/metadata/preview', params: { id: sample.id, type: 'sample' }

      expect(JSON.parse(response.body)).to eq(
        'metadata' => [{ 'element_type' => 'Sample', 'metadata_xml' => '<resource/>' }],
      )
    end
  end
end
