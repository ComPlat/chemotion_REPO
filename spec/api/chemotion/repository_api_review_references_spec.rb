# frozen_string_literal: true

require 'rails_helper'

# A submission's references are 'detail' while it is under review; on acceptance
# ReviewProcess#public_literature turns them 'public'. The review page keeps showing them.
describe 'References on the review page' do # rubocop:disable RSpec/DescribeClass
  let(:submitter) { create(:person) }
  let(:reaction) { create(:reaction, creator: submitter) }
  let(:product) { create(:sample, creator: submitter) }
  let(:state) { Publication::STATE_ACCEPTED }

  def publish(element)
    create(:publication, element: element, element_type: element.class.name, state: state,
                         published_by: submitter.id, taggable_data: {})
  end

  def cite(element, category)
    create(:literature).tap do |literature|
      create(:literal, literature: literature, element: element, category: category, user: submitter,
                       litype: 'citedOwn')
    end
  end

  def json
    expect(response).to have_http_status(:success)
    JSON.parse(response.body).tap { |body| expect(body['error']).to be_nil }
  end

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(submitter) # rubocop:disable RSpec/AnyInstance
    allow(Repo::FetchHandler).to receive(:find_embargo_collection).and_return(nil)
    ReactionsProductSample.create!(reaction: reaction, sample: product)
    collection = create(:collection, user: submitter)
    CollectionsReaction.create!(collection: collection, reaction: reaction)
    CollectionsSample.create!(collection: collection, sample: product)
    publish(reaction)
    publish(product)
  end

  describe 'GET /api/v1/repository/reaction' do
    it 'lists the public and the detail references of the reaction and of its products' do
      ids = [cite(reaction, 'public'), cite(reaction, 'detail'), cite(product, 'public')].map(&:id)
      get '/api/v1/repository/reaction', params: { id: reaction.id }
      expect(json.dig('reaction', 'literatures').pluck('id')).to match_array(ids)
    end
  end

  describe 'GET /api/v1/repository/sample' do
    it 'lists the public and the detail references of the sample' do
      ids = [cite(product, 'public'), cite(product, 'detail')].map(&:id)
      get '/api/v1/repository/sample', params: { id: product.id }
      expect(json['literatures'].pluck('id')).to match_array(ids)
    end
  end
end
