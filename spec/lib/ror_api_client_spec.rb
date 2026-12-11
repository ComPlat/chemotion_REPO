# frozen_string_literal: true

require 'rails_helper'

RSpec.describe RorApiClient do
  describe '.search_organization' do
    it 'returns nil when name is blank' do
      expect(described_class.search_organization('', 'Germany')).to be_nil
    end

    it 'returns the best-matching organization on a successful response' do
      body = {
        number_of_results: 1,
        items: [
          {
            'id' => 'https://ror.org/04t3en479',
            'names' => [{ 'value' => 'Karlsruhe Institute of Technology', 'types' => ['ror_display'] }],
            'locations' => [{ 'geonames_details' => { 'country_name' => 'Germany' } }],
          },
        ],
      }.to_json
      response = instance_double(Net::HTTPResponse, code: '200', body: body)
      allow(Net::HTTP).to receive(:get_response).and_return(response)

      result = described_class.search_organization('Karlsruhe Institute of Technology', 'Germany')

      expect(result[:ror_id]).to eq '04t3en479'
      expect(result[:name]).to eq 'Karlsruhe Institute of Technology'
    end

    it 'returns nil and logs when the request errors' do
      allow(Net::HTTP).to receive(:get_response).and_raise(Timeout::Error)
      allow(Rails.logger).to receive(:error)

      expect(described_class.search_organization('KIT', 'Germany')).to be_nil
      expect(Rails.logger).to have_received(:error)
    end
  end
end
