# frozen_string_literal: true

require 'rails_helper'

# A new version of a product that came with a new version of its reaction is submitted with that
# reaction. Submitting it on its own made a second, separate submission and dropped the product
# from the reaction's.
describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user_id: user.id) }
  let(:sample) { create(:sample, creator: user) }
  let(:previous_doi) { create(:doi, molecule_count: 1) }
  let(:tag_data) do
    { 'previous_version' => { 'id' => 1, 'license' => 'CC BY', 'doi' => { 'id' => previous_doi.id } },
      'reaction_id' => 2 }
  end
  let(:versioning) { 'true' }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => versioning))
    allow(SubmittingJob).to receive(:perform_now)
    CollectionsSample.create!(collection: collection, sample: sample)
    sample.tag.update!(taggable_data: (sample.tag.taggable_data || {}).merge(tag_data))
  end

  def submit
    post '/api/v1/repository/publishSample',
         params: { id: sample.id, analysesIds: sample.analyses.ids, license: 'CC BY',
                   addMe: true, addGroupLead: false }, as: :json
  end

  it 'refuses a product of a new reaction version' do
    submit

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)['error']).to include('submit the reaction')
    expect(SubmittingJob).not_to have_received(:perform_now)
  end

  it 'still reserves its DOIs, which the reaction submission uses' do
    put '/api/v1/repository/publishSample/dois',
        params: { id: sample.id, analysesIds: sample.analyses.ids, license: 'CC BY',
                  addMe: true, addGroupLead: false }, as: :json

    expect(response).to have_http_status(:ok)
    expect(sample.reload.doi).to be_present
  end

  context 'when the product was versioned on its own' do
    let(:tag_data) { super().merge('replace_in_publication' => true) }

    it 'submits it by itself' do
      submit

      expect(SubmittingJob).to have_received(:perform_now)
    end
  end

  context 'when versioning is off' do
    let(:versioning) { 'false' }

    it 'does not look at versions' do
      submit

      expect(SubmittingJob).to have_received(:perform_now)
    end
  end
end
