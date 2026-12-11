# frozen_string_literal: true

require 'rails_helper'

# A scheme-only reaction, its products and their analyses hold reserved DOIs that are never
# registered at DataCite. No public endpoint hands one out.
describe Chemotion::PublicRepoAPI do
  let(:nmr_kind) { 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)' }
  let(:reaction_pub) do
    create(:publication, element_type: 'Reaction', taggable_data: { 'scheme_only' => true },
                         metadata_xml: '<resource/>', oai_metadata_xml: '<resource/>')
  end
  let(:analysis) { create(:container, container_type: 'analysis', extended_metadata: { 'kind' => nmr_kind }) }
  let!(:analysis_pub) do
    create(:publication, element: analysis, parent: reaction_pub, taggable_data: { 'scheme_only' => true })
  end
  let!(:regular_pub) { create(:publication, element_type: 'Reaction') }

  describe 'GET /api/v1/public/metadata/publications' do
    it 'lists no scheme-only publication' do
      get '/api/v1/public/metadata/publications', params: { type: 'Reaction', offset: 0, limit: 100 }

      list = JSON.parse(response.body)['publications']
      expect(list).to include(end_with(regular_pub.doi.suffix))
      expect(list).not_to include(end_with(reaction_pub.doi.suffix))
    end
  end

  {
    'download' => 'the DataCite record',
    'download_json' => 'the JSON-LD',
    'jsonld' => 'the JSON-LD',
  }.each do |endpoint, record|
    describe "GET /api/v1/public/metadata/#{endpoint}" do
      it "serves no #{record} of a scheme-only reaction" do
        get "/api/v1/public/metadata/#{endpoint}", params: { type: 'reaction', id: reaction_pub.element_id }

        expect(response).to have_http_status(:not_found)
      end

      it "serves no #{record} of an analysis under one, found by its suffix" do
        get "/api/v1/public/metadata/#{endpoint}", params: { inchikey: analysis_pub.doi.suffix }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'GET /api/v1/public/download/bagit/:id' do
    it 'serves no package of a scheme-only publication' do
      get "/api/v1/public/download/bagit/#{analysis_pub.id}"

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET /api/v1/public/download/list' do
    before do
      regular_analysis = create(:container, container_type: 'analysis', extended_metadata: { 'kind' => nmr_kind })
      create(:publication, element: regular_analysis, parent: regular_pub,
                           taggable_data: { 'zip_download_url' => 'zip/b' })
      analysis_pub.update!(taggable_data: analysis_pub.taggable_data.merge('zip_download_url' => 'zip/a'))
    end

    it 'lists no package of an analysis under a scheme-only reaction' do
      get '/api/v1/public/download/list', params: { type: 'Container', kind: 'NMR', offset: 0, limit: 100 }

      expect(JSON.parse(response.body)['publications']).to eq(['zip/b'])
    end
  end
end
