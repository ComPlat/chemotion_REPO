# frozen_string_literal: true

require 'rails_helper'

# A scheme-only reaction may be submitted with analyses; the selected ones are
# handed to the submission job, which publishes them with the scheme.
describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:product) { create(:sample, creator: user) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:embargoed) { create(:collection, user_id: User.chemotion_user.id, label: 'Embargoed Publications') }
  let(:bundle) { create(:collection, user_id: User.chemotion_user.id, label: 'Bundle', parent: embargoed) }
  let(:analysis) do
    product.container.analyses_container.create_analysis_with_dataset!(name: 'NMR').parent.tap do |ana|
      ana.update!(extended_metadata: { 'kind' => 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)' })
    end
  end

  before do
    User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    allow(user).to receive(:publication_embargo_collection).and_return(embargoed)
    allow(SubmittingJob).to receive(:perform_now)
    collection = create(:collection, user_id: user.id)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
    ReactionsProductSample.create!(reaction: reaction, sample: product)
  end

  def publish_scheme(extra = {})
    post '/api/v1/repository/publishReactionScheme',
         params: { id: reaction.id, temperature: { valueUnit: '°C' }, duration: { dispUnit: 'Hour(s)' },
                   products: [{ id: product.id }], schemeDesc: false, embargo: bundle.id,
                   license: 'CC BY', addMe: true, addGroupLead: false }.merge(extra), as: :json
  end

  it 'passes the selected analyses on to the submission' do
    publish_scheme(analysesIds: [analysis.id])

    expect(response).to have_http_status(:created)
    expect(SubmittingJob).to have_received(:perform_now)
      .with(hash_including('analysesIds' => [analysis.id], 'scheme_only' => true), 'Reaction', anything, user.id)
  end

  it 'still submits a scheme without analyses' do
    publish_scheme

    expect(response).to have_http_status(:created)
    expect(SubmittingJob).to have_received(:perform_now)
      .with(hash_including('analysesIds' => [], 'scheme_only' => true), 'Reaction', anything, user.id)
  end

  it 'refuses an analysis without an ontology term' do
    analysis.update!(extended_metadata: { 'kind' => 'NMR' })
    publish_scheme(analysesIds: [analysis.id])

    expect(response).to have_http_status(:not_found)
    expect(SubmittingJob).not_to have_received(:perform_now)
  end
end
