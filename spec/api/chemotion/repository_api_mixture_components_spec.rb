# frozen_string_literal: true

require 'rails_helper'

# The review and embargo pages load a submitted sample from GET /repository/sample and a
# submitted reaction from GET /repository/reaction; a mixture sample, or a mixture product
# of the reaction, lists its components.
describe Chemotion::RepositoryAPI do
  let(:user) { create(:person) }
  let(:molecule) { create(:molecule, iupac_name: 'benzoic acid') }
  let(:sample) { create(:sample, creator: user, sample_type: Sample::SAMPLE_TYPE_MIXTURE) }
  let(:collection) { create(:collection, user_id: user.id) }
  let(:expected_components) do
    contain_exactly(
      a_hash_including('name' => 'acid', 'material_group' => 'solid', 'reference' => true,
                       'molecule' => a_hash_including('iupac_name' => 'benzoic acid')),
    )
  end

  before do
    User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil))
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    CollectionsSample.create!(collection: collection, sample: sample)
    create(:component, sample: sample, name: 'acid', position: 0,
                       component_properties: { 'molecule_id' => molecule.id, 'material_group' => 'solid',
                                               'reference' => true, 'equivalent' => 1 })
  end

  describe 'GET /api/v1/repository/sample' do
    before do
      create(:publication, element: sample, state: Publication::STATE_PENDING, published_by: user.id)
    end

    it 'lists the components of a mixture under review' do
      get '/api/v1/repository/sample.json', params: { id: sample.id, is_public: false }

      expect(JSON.parse(response.body).dig('sample', 'components')).to expected_components
    end
  end

  describe 'GET /api/v1/repository/reaction' do
    let(:reaction) { create(:reaction, creator: user) }

    before do
      CollectionsReaction.create!(collection: collection, reaction: reaction)
      ReactionsProductSample.create!(reaction: reaction, sample: sample)
      create(:publication, element: reaction, element_type: 'Reaction', state: Publication::STATE_PENDING,
                           published_by: user.id)
    end

    it 'lists the components of a mixture product under review' do
      get '/api/v1/repository/reaction.json', params: { id: reaction.id, is_public: false }

      product = JSON.parse(response.body).dig('reaction', 'products').find { |p| p['id'] == sample.id }
      expect(product['components']).to expected_components
    end
  end
end
