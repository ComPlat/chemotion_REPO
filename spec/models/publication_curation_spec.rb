# frozen_string_literal: true

require 'rails_helper'

# Whatever serializes a publication leaves the curation data out of its review
# blob, unless the caller names a reviewer.
describe Publication do
  let(:reviewer) { create(:person) }
  let(:publication) do
    create(:publication, element: create(:reaction), state: Publication::STATE_PENDING, taggable_data: {},
                         review: { 'history' => [{ 'type' => 'submit' }, { 'type' => 'curation', 'run' => 1 }],
                                   'curation' => { 'runs' => [{ 'run' => 1 }] } })
  end

  before { allow(User).to receive(:reviewer_ids).and_return([reviewer.id]) }

  it 'leaves the curation data out by default' do
    expect(publication.as_json['review']).to eq('history' => [{ 'type' => 'submit' }])
  end

  it 'leaves it out of a JSON response' do
    expect(JSON.parse({ publication: publication }.to_json).dig('publication', 'review')).not_to have_key('curation')
  end

  it 'keeps it for a reviewer' do
    expect(publication.serializable_hash(review_for: reviewer.id)['review']).to eq(publication.review)
  end
end
