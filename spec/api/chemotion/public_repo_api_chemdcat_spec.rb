# frozen_string_literal: true

require 'rails_helper'

# The ChemDCAT-AP endpoints identify a publication by its own id (the number in
# CRD-/CRR-) or by DOI suffix, unlike the other /public/metadata endpoints,
# which take element id + type.
describe Chemotion::PublicRepoAPI do
  # Offset the reaction ids so a publication id never equals an element id.
  let(:publication) do
    create_list(:reaction, 3)
    create(:publication, element_type: 'Reaction')
  end
  let(:payload) { { '@type' => 'ReactionMonitoringDataset' } }

  before do
    allow(JsonLd::ChemDcatApService).to receive(:render).and_return(payload)
  end

  describe 'GET /api/v1/public/metadata/chemdcat' do
    it 'finds the publication by publication_id' do
      get '/api/v1/public/metadata/chemdcat', params: { publication_id: publication.id }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq(payload)
      expect(JsonLd::ChemDcatApService).to have_received(:render).with(publication)
    end

    it 'finds the publication by DOI suffix' do
      get '/api/v1/public/metadata/chemdcat', params: { inchikey: publication.doi.suffix }

      expect(response).to have_http_status(:ok)
      expect(JsonLd::ChemDcatApService).to have_received(:render).with(publication)
    end

    it 'does not treat publication_id as an element id' do
      expect(publication.element_id).not_to eq(publication.id)
      get '/api/v1/public/metadata/chemdcat', params: { publication_id: publication.element_id }

      expect(JsonLd::ChemDcatApService).not_to have_received(:render).with(publication)
    end

    it 'no longer accepts element id + type' do
      get '/api/v1/public/metadata/chemdcat', params: { type: 'reaction', id: publication.element_id }

      expect(response).to have_http_status(:bad_request)
    end

    it 'requires exactly one of publication_id and inchikey' do
      get '/api/v1/public/metadata/chemdcat',
          params: { publication_id: publication.id, inchikey: publication.doi.suffix }

      expect(response).to have_http_status(:bad_request)
    end

    it 'answers 404 for a publication that is not completed' do
      publication.update_columns(state: 'pending') # rubocop:disable Rails/SkipsModelValidations
      get '/api/v1/public/metadata/chemdcat', params: { publication_id: publication.id }

      expect(response).to have_http_status(:not_found)
    end

    it 'answers 422 with the reason when the element type is unsupported' do
      allow(JsonLd::ChemDcatApService).to receive(:render)
        .and_raise(JsonLd::ChemDcatApService::UnsupportedElementTypeError, 'not supported')
      get '/api/v1/public/metadata/chemdcat', params: { publication_id: publication.id }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(JSON.parse(response.body)).to eq('error' => 'not supported')
    end
  end

  describe 'the download endpoints' do
    it 'names the JSON-LD file after the publication id' do
      get '/api/v1/public/metadata/download_chemdcat', params: { publication_id: publication.id }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Disposition'])
        .to match(/filename=ChemDCAT-AP_Reaction_#{publication.id}-\d{14}\.jsonld/)
    end

    it 'names the Turtle file after the publication id' do
      allow(JsonldToTurtle::Converter).to receive(:convert).and_return("<a> <b> <c> .\n")
      get '/api/v1/public/metadata/download_chemdcat_turtle', params: { publication_id: publication.id }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Disposition'])
        .to match(/filename=ChemDCAT-AP_Reaction_#{publication.id}-\d{14}\.ttl/)
    end
  end

  # The element id + type lookup the other metadata endpoints use is unchanged.
  it 'keeps element id + type on the non-ChemDCAT metadata endpoints' do
    allow(JsonldConverterService).to receive(:convert_publication).and_return("<a> <b> <c> .\n")
    get '/api/v1/public/metadata/turtle', params: { type: 'reaction', id: publication.element_id }

    expect(response).to have_http_status(:ok)
    expect(JsonldConverterService).to have_received(:convert_publication).with(publication, format: :turtle)
  end
end
