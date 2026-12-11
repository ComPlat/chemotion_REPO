# frozen_string_literal: true

require 'rails_helper'

describe LandingPageMetadata do
  subject(:metadata) { described_class.new(publication, base_url: 'https://repo.example') }

  let(:publication) { create(:publication, element_type: 'Reaction') }

  describe '#json_ld_script' do
    before { allow(publication).to receive(:json_ld) }

    it 'cannot be broken out of by the content it embeds' do
      allow(publication).to receive(:json_ld_record).and_return('name' => '</script><b>x</b>')

      expect(metadata.json_ld_script).not_to include('</script>', '<b>')
    end

    it 'embeds the record stored at publish time' do
      allow(publication).to receive(:json_ld_record).and_return('name' => 'stored')

      expect(JSON.parse(metadata.json_ld_script)).to eq('name' => 'stored')
    end

    # Building it calls OLS and dx.doi.org; publications:store_json_ld fills
    # in the publications that have none.
    it 'never builds the record on a page view' do
      expect(metadata.json_ld_script).to be_nil
      metadata.link_header
      expect(publication).not_to have_received(:json_ld)
    end
  end

  describe '#title' do
    it 'takes the DataCite title' do
      publication.metadata_xml = <<~XML
        <resource xmlns="http://datacite.org/schema/kernel-4"><titles><title>Benzene</title></titles></resource>
      XML

      expect(metadata.title).to eq('Benzene')
    end

    it 'falls back to the DOI without DataCite metadata' do
      expect(metadata.title).to eq("Reaction #{publication.doi.full_doi}")
    end
  end

  describe '#link_header' do
    let(:publication) { create(:publication, element: analysis) }
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }

    it 'caps the files it lists' do
      create_list(:attachment, described_class::MAX_HEADER_ITEMS + 1, attachable: dataset)

      expect(metadata.link_header.scan('rel="item"').size).to eq(described_class::MAX_HEADER_ITEMS)
    end

    it 'drops links that would break the header' do
      publication.taggable_data = { 'creators' => [{ 'ORCID' => "0000>\r\nX-Evil: 1" }] }

      expect(metadata.link_header).not_to include('X-Evil', 'rel="author"')
    end
  end

  describe 'the item links of a reaction' do
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let!(:attachment) { create(:attachment, attachable: dataset) }

    before { create(:publication, element: analysis, parent: publication) }

    it 'links the files of its analyses' do
      expect(metadata.links.select { |l| l.rel == 'item' }.map(&:href))
        .to eq(["https://repo.example/api/v1/public/download/attachment?id=#{attachment.id}"])
    end
  end

  describe '#links' do
    it 'links the JSON-LD record whether or not it is stored' do
      expect(metadata.links.map(&:type)).to include('application/ld+json')
    end

    it 'links no JSON-LD record for a collection, which has none' do
      collection_page = described_class.new(create(:publication, element: create(:collection)), base_url: '')

      expect(collection_page.links.map(&:type)).not_to include('application/ld+json')
    end

    it 'omits the licence when there is none' do
      publication.taggable_data = { 'license' => 'No License' }

      expect(metadata.links.map(&:rel)).not_to include('license')
    end
  end
end
