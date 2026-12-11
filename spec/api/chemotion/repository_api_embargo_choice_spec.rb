# frozen_string_literal: true

require 'rails_helper'

# The single-element submissions accept only an embargo bundle the embargo list
# offers the submitter; the bulk submission is covered in its own spec.
describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:other) { create(:person) }
  let(:sample) { create(:sample, creator: user) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:embargoed) { create(:collection, user_id: User.chemotion_user.id, label: 'Embargoed Publications') }
  let(:own_bundle) { create(:collection, user_id: User.chemotion_user.id, label: 'Bundle', parent: embargoed) }
  let(:foreign_bundle) { create(:collection, user_id: other.id) }
  let(:common) { { license: 'CC BY', addMe: true, addGroupLead: false } }

  before do
    User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    allow(user).to receive(:publication_embargo_collection).and_return(embargoed)
    allow(SubmittingJob).to receive(:perform_now)
    collection = create(:collection, user_id: user.id)
    CollectionsSample.create!(collection: collection, sample: sample)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
  end

  def expect_refused
    expect(response).to have_http_status(:forbidden)
    expect(JSON.parse(response.body)['error']).to eq('You may not submit to this embargo bundle')
  end

  def publish_sample(embargo)
    post '/api/v1/repository/publishSample',
         params: common.merge(id: sample.id, analysesIds: sample.analyses.ids, embargo: embargo), as: :json
  end

  def publish_reaction(embargo)
    analyses_ids = reaction.analyses.ids + reaction.samples.flat_map { |s| s.analyses.ids }
    post '/api/v1/repository/publishReaction',
         params: common.merge(id: reaction.id, analysesIds: analyses_ids, embargo: embargo), as: :json
  end

  it 'submits a sample into the user\'s own bundle' do
    publish_sample(own_bundle.id)

    expect(response).to have_http_status(:created)
    expect(SubmittingJob).to have_received(:perform_now)
  end

  it 'refuses to submit a sample into someone else\'s bundle' do
    publish_sample(foreign_bundle.id)

    expect_refused
    expect(SubmittingJob).not_to have_received(:perform_now)
  end

  it 'submits a reaction into the user\'s own bundle' do
    publish_reaction(own_bundle.id)

    expect(response).to have_http_status(:created)
    expect(SubmittingJob).to have_received(:perform_now)
  end

  it 'refuses to submit a reaction into someone else\'s bundle' do
    publish_reaction(foreign_bundle.id)

    expect_refused
    expect(SubmittingJob).not_to have_received(:perform_now)
  end

  it 'refuses to submit a reaction scheme into someone else\'s bundle' do
    post '/api/v1/repository/publishReactionScheme',
         params: common.merge(id: reaction.id, temperature: { valueUnit: '°C' }, duration: { dispUnit: 'Hour(s)' },
                              products: [{ id: sample.id }], schemeDesc: false,
                              embargo: foreign_bundle.id), as: :json

    expect_refused
    expect(SubmittingJob).not_to have_received(:perform_now)
  end
end
