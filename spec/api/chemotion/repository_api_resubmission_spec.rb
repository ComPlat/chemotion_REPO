# frozen_string_literal: true

require 'rails_helper'

# A second submission of an element whose first one is still in review is
# refused by the request itself, not left to fail in the job after the
# submitter was told it was being processed.
describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:sample) { create(:sample, creator: user) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:common) { { license: 'CC BY', addMe: true, addGroupLead: false, embargo: -1 } }
  let(:state) { Publication::STATE_PENDING }

  before do
    User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    allow(SubmittingJob).to receive(:perform_now)
    allow(BulkSubmittingJob).to receive(:perform_now)
    collection = create(:collection, user_id: user.id)
    CollectionsSample.create!(collection: collection, sample: sample)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
  end

  def publish_sample
    post '/api/v1/repository/publishSample',
         params: common.merge(id: sample.id, analysesIds: sample.analyses.ids), as: :json
  end

  def publish_reaction
    analyses_ids = reaction.analyses.ids + reaction.samples.flat_map { |s| s.analyses.ids }
    post '/api/v1/repository/publishReaction',
         params: common.merge(id: reaction.id, analysesIds: analyses_ids), as: :json
  end

  def expect_refused(label)
    expect(response).to have_http_status(:conflict)
    expect(JSON.parse(response.body)['error']).to eq("#{label} already has a submission awaiting review")
  end

  context 'when the sample has a submission awaiting review' do
    before { create(:publication, original_element: sample, state: state, published_by: user.id) }

    it 'refuses to queue another' do
      publish_sample

      expect_refused("Sample #{sample.short_label}")
      expect(SubmittingJob).not_to have_received(:perform_now)
    end

    it 'leaves the badge to the submission in review' do
      expect { publish_sample }.not_to(change { sample.tag.reload.taggable_data['publish_pending'] })
    end

    it 'refuses it in a bulk submission too' do
      post '/api/v1/repository/publishBulk',
           params: common.merge(elements: [{ type: 'Sample', id: sample.id, analysesIds: sample.analyses.ids }]),
           as: :json

      expect_refused("Sample #{sample.short_label}")
      expect(BulkSubmittingJob).not_to have_received(:perform_now)
    end
  end

  context 'when the reaction was sent back for revision' do
    let(:state) { Publication::STATE_REVIEWED }

    before { create(:publication, original_element: reaction, state: state, published_by: user.id) }

    it 'refuses to queue another' do
      publish_reaction

      expect_refused("Reaction #{reaction.short_label}")
      expect(SubmittingJob).not_to have_received(:perform_now)
    end
  end

  context 'when the earlier submission was declined' do
    before do
      create(:publication, original_element: reaction, state: Publication::STATE_DECLINED, published_by: user.id)
    end

    it 'queues the new one' do
      publish_reaction

      expect(response).to have_http_status(:created)
      expect(SubmittingJob).to have_received(:perform_now)
    end
  end
end
