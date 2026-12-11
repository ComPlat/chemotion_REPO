# frozen_string_literal: true

require 'rails_helper'

# The curation results in review['curation'] are for the reviewers: the review
# actions answer group leads with the whole review blob, so the key is taken out
# for them. A resubmission checks the revised reaction again.
describe Repo::ReviewProcess do
  let(:submitter) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:group_lead) { create(:person) }
  let(:reaction) { create(:reaction, creator: submitter) }
  let!(:root) do
    create(:publication, element: reaction, state: Publication::STATE_REVIEWED, published_by: submitter.id,
                         taggable_data: {},
                         review: { 'history' => [], 'reviewers' => [group_lead.id],
                                   'curation' => { 'runs' => [{ 'run' => 1, 'status' => 'done' }] } })
  end

  before { allow(User).to receive(:reviewer_ids).and_return([reviewer.id]) }

  def review_for(user_id)
    described_class.new({ type: 'reaction', id: reaction.id }, user_id, 'comments')
                   .send(:process_review_info)[:review]
  end

  describe '#process_review_info' do
    it 'shows the curation results to a reviewer' do
      expect(review_for(reviewer.id)).to have_key('curation')
    end

    it 'hides them from a group lead' do
      review = review_for(group_lead.id)

      expect(review).not_to have_key('curation')
      expect(review).to have_key('reviewers')
    end
  end

  describe '#process_submit' do
    let(:review_process) { described_class.new({ type: 'reaction', id: reaction.id }, submitter.id, 'submit') }

    before do
      allow(review_process).to receive(:element_submit)
      allow(review_process).to receive(:pub_update_state)
      allow(Repo::Curation).to receive(:start_run)
    end

    it 'checks the resubmitted reaction again' do
      review_process.send(:process_submit)

      expect(Repo::Curation).to have_received(:start_run).with(root, 'resubmission')
    end
  end
end
