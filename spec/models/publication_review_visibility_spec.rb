# frozen_string_literal: true

require 'rails_helper'

# A publication's review is for the reviewers, its submitters and the group leaders the submitter
# named, all as the root publication - the submission - records them.
RSpec.describe Publication do
  let(:submitter) { create(:person) }
  let(:co_submitter) { create(:person) }
  let(:group_leader) { create(:person) }
  let(:reviewer) { create(:person) }
  let(:submission) do
    create(:publication, element_type: 'Reaction', state: Publication::STATE_PENDING, published_by: submitter.id,
                         review: { 'history' => [{ 'comment' => 'Fix the yield' }],
                                   'submitters' => [co_submitter.id], 'reviewers' => [group_leader.id] })
  end
  # an analysis published under the reaction, whose own review names no one
  let(:analysis) do
    create(:publication, element_type: 'Container', parent: submission, state: Publication::STATE_PENDING,
                         published_by: submitter.id, review: { 'history' => [{ 'comment' => 'Wrong solvent' }] })
  end

  before { allow(User).to receive(:reviewer_ids).and_return([reviewer.id]) }

  describe '#review_visible_to?' do
    it 'is true for the reviewers, the submitters and the group leaders, on the analysis as well' do
      [reviewer, submitter, co_submitter, group_leader].each do |user|
        expect([submission.review_visible_to?(user), analysis.review_visible_to?(user)]).to eq([true, true])
      end
    end

    it 'is false for anyone else, logged in or not' do
      [create(:person), build(:anonymous), nil].each do |user|
        expect([submission.review_visible_to?(user), analysis.review_visible_to?(user)]).to eq([false, false])
      end
    end
  end

  describe '#seen_by' do
    it 'keeps the review for a group leader' do
      expect(analysis.seen_by(group_leader)).to eq(analysis)
    end

    it 'leaves it out for anyone else' do
      expect(analysis.seen_by(create(:person))['review']).to eq({})
    end
  end
end
