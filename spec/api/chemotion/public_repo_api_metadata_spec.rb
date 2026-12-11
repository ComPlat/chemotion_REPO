# frozen_string_literal: true

require 'rails_helper'

# The landing page's signposting links advertise these records by media type,
# and FAIR checkers compare it with the Content-Type served.
describe Chemotion::PublicRepoAPI do
  let(:xml) { '<resource xmlns="http://datacite.org/schema/kernel-4"/>' }
  let(:publication) { create(:publication, element_type: 'Reaction', metadata_xml: xml) }
  let(:query) { { type: 'reaction', id: publication.element_id } }

  describe 'GET /api/v1/public/metadata/download' do
    before { get '/api/v1/public/metadata/download', params: query }

    it 'serves the DataCite record as DataCite XML, still as a download' do
      expect(response.media_type).to eq('application/vnd.datacite.datacite+xml')
      expect(response.headers['Content-Disposition']).to start_with('attachment')
      expect(response.body).to eq(xml)
    end
  end

  describe 'GET /api/v1/public/metadata/jsonld' do
    before do
      allow_any_instance_of(Publication).to receive(:json_ld).and_return('@id' => 'x') # rubocop:disable RSpec/AnyInstance
      get '/api/v1/public/metadata/jsonld', params: query
    end

    it 'serves the record as JSON-LD' do
      expect(response.media_type).to eq('application/ld+json')
      expect(JSON.parse(response.body)).to eq('@id' => 'x')
    end

    context 'with a record stored at publish time' do
      let(:publication) do
        create(:publication, element_type: 'Reaction').tap do |pub|
          allow(pub).to receive(:json_ld).and_return('@context' => 'c', '@id' => 'stored')
          pub.store_json_ld!
        end
      end

      it 'serves the stored record, as the landing page embeds it' do
        expect(response.body).to eq('{"@context":"c","@id":"stored"}')
      end
    end
  end

  describe 'GET /api/v1/public/export_metadata' do
    it 'answers 404 for a dataset id that does not exist' do
      get '/api/v1/public/export_metadata', params: { id: 0 }

      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)).to eq('error' => '404 Dataset not found')
    end

    it 'answers 404 for a dataset that is not published' do
      get '/api/v1/public/export_metadata', params: { id: create(:container).id }

      expect(response).to have_http_status(:not_found)
      expect(JSON.parse(response.body)).to eq('error' => '404 Publication not found')
    end
  end
end
