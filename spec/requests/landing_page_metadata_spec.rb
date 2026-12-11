# frozen_string_literal: true

require 'rails_helper'

describe 'Landing page metadata' do
  let(:analysis) { create(:container, container_type: 'analysis') }
  let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
  let!(:attachment) { create(:attachment, attachable: dataset) }
  let(:creators) { [{ 'name' => 'Ada Lovelace', 'ORCID' => '0000-0002-1825-0097' }] }
  let!(:publication) do
    create(:publication, element: analysis, taggable_data: { 'license' => 'CC BY', 'creators' => creators })
  end
  let(:doi_url) { "https://doi.org/#{publication.doi.full_doi}" }
  let(:path) { "/home/publications/datasets/#{analysis.id}" }
  let(:headers) { {} }

  def head
    Nokogiri::HTML(response.body).at('head')
  end

  def link_hrefs(rel)
    head.css("link[rel='#{rel}']").map { |link| link['href'] }
  end

  before do
    # The unit CI job has no built assets: its node_modules lack the postinstall
    # patch to ag-grid's CSS, so any Sprockets lookup (stylesheet, favicon)
    # compiles the stylesheets and fails, and no packs are compiled. The
    # metadata under test depends on neither, so asset paths stay uncompiled.
    allow_any_instance_of(ActionView::Base).to receive(:compute_asset_path) { |_view, source, _opts| "/assets/#{source}" }
    allow_any_instance_of(ActionView::Base).to receive(:javascript_pack_tag).and_return('')
    # As publishing does; the page itself never builds the record.
    publication.store_json_ld!
    get path, headers: headers
  end

  it 'embeds JSON-LD identified by the DOI' do
    script = head.at('script[type="application/ld+json"]')

    expect(JSON.parse(script.text)['@id']).to eq(doi_url)
  end

  it 'links the DOI' do
    expect(link_hrefs('cite-as')).to eq([doi_url])
  end

  it 'links the DataCite and JSON-LD records' do
    expect(link_hrefs('describedby')).to contain_exactly(
      "http://www.example.com/api/v1/public/metadata/download?type=container&id=#{analysis.id}",
      "http://www.example.com/api/v1/public/metadata/jsonld?type=container&id=#{analysis.id}",
    )
  end

  it 'links the licence' do
    expect(link_hrefs('license')).to eq([publication.rights_data[:rightsURI]])
  end

  it 'links the files' do
    expect(link_hrefs('item')).to eq(["http://www.example.com/api/v1/public/download/attachment?id=#{attachment.id}"])
  end

  it 'links the authors by ORCID' do
    expect(link_hrefs('author')).to eq(['https://orcid.org/0000-0002-1825-0097'])
  end

  it 'declares the schema.org type' do
    expect(link_hrefs('type')).to include('https://schema.org/Dataset')
  end

  it 'adds citation meta tags' do
    expect(head.at('meta[name="citation_doi"]')['content']).to eq(publication.doi.full_doi)
    expect(head.at('meta[name="citation_author"]')['content']).to eq('Ada Lovelace')
  end

  it 'sends the signposting links as a Link header' do
    expect(response.headers['Link']).to include(%(<#{doi_url}>; rel="cite-as"), 'rel="item"; type=')
  end

  context 'when the client asks for JSON-LD' do
    let(:headers) { { 'Accept' => 'application/ld+json' } }

    it 'returns the JSON-LD record' do
      expect(response.media_type).to eq('application/ld+json')
      # parsed_body only knows application/json.
      expect(JSON.parse(response.body)['@id']).to eq(doi_url) # rubocop:disable Rails/ResponseParsedBody
    end
  end

  context 'when the client asks for JSON-LD that is not stored yet' do
    let(:headers) { { 'Accept' => 'application/ld+json' } }

    before do
      FileUtils.rm_f(publication.json_ld_file_path)
      get path, headers: headers
    end

    it 'sends it to the JSON-LD record' do
      expect(response).to have_http_status(:see_other)
      expect(response.location).to eq(
        "http://www.example.com/api/v1/public/metadata/jsonld?type=container&id=#{analysis.id}",
      )
    end
  end

  context 'when a browser-like Accept header carries a malformed type' do
    let(:headers) { { 'Accept' => 'text/html, */*, foo' } }

    it 'renders the page' do
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/html')
    end
  end

  context 'when the client asks for plain JSON' do
    let(:headers) { { 'Accept' => 'application/json' } }

    it 'returns the JSON-LD record as JSON' do
      expect(response.media_type).to eq('application/json')
      expect(response.parsed_body['@id']).to eq(doi_url)
    end
  end

  context 'when the client writes the media type in another case' do
    let(:headers) { { 'Accept' => 'Application/LD+JSON' } }

    it 'returns the JSON-LD record' do
      expect(response.media_type).to eq('application/ld+json')
    end
  end

  context 'when the client asks for DataCite XML' do
    let(:headers) { { 'Accept' => 'application/vnd.datacite.datacite+xml' } }
    let!(:publication) do
      create(:publication, element: analysis, metadata_xml: '<resource xmlns="http://datacite.org/schema/kernel-4"/>')
    end

    it 'returns the registered DataCite record' do
      expect(response.media_type).to eq('application/vnd.datacite.datacite+xml')
      expect(response.body).to eq(publication.metadata_xml)
    end
  end

  context 'when a browser asks' do
    let(:headers) { { 'Accept' => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8' } }

    it 'renders the page' do
      expect(response.media_type).to eq('text/html')
      expect(response.headers['Vary']).to eq('Accept')
    end
  end

  context 'with a sample whose DOI suffix looks like a format' do
    let(:sample) { create(:sample) }
    let(:doi) { create(:doi, doiable: sample, inchikey: 'FAKEINCHIKEY', molecule_count: 1) }
    let!(:publication) { create(:publication, element: sample, doi: doi) }
    let(:path) { "/home/publications/molecules/#{sample.molecule_id}/#{publication.doi.suffix}" }
    let(:headers) { { 'Accept' => 'application/ld+json' } }

    it 'still negotiates on Accept' do
      expect(publication.doi.suffix).to end_with('.1')
      expect(response.media_type).to eq('application/ld+json')
    end
  end

  context 'when the publication is not completed' do
    let(:publication) { create(:publication, element: analysis, state: Publication::STATE_PENDING) }

    it 'renders the plain page' do
      expect(response).to have_http_status(:ok)
      expect(head.at('script[type="application/ld+json"]')).to be_nil
      expect(link_hrefs('cite-as')).to be_empty
    end

    it 'sends no Link header' do
      expect(response.headers['Link']).to be_nil
    end
  end

  context 'with a page that is not a landing page' do
    let(:path) { '/home/publications' }

    it 'renders the plain page' do
      expect(response).to have_http_status(:ok)
      expect(link_hrefs('cite-as')).to be_empty
    end

    %w[application/ld+json application/json].each do |media_type|
      context "when the client asks for #{media_type}" do
        let(:headers) { { 'Accept' => media_type } }

        it 'renders the plain page' do
          expect(response).to have_http_status(:ok)
          expect(response.media_type).to eq('text/html')
        end
      end
    end
  end

  context 'with a page outside the landing pages' do
    let(:path) { '/about' }

    %w[application/ld+json application/vnd.datacite.datacite+xml].each do |media_type|
      context "when the client asks for #{media_type}" do
        let(:headers) { { 'Accept' => media_type } }

        it 'labels the page HTML' do
          expect(response.media_type).to eq('text/html')
        end
      end
    end
  end

  context 'when the client asks for a record the publication lacks' do
    let(:collection) { create(:collection) }
    let(:publication) { create(:publication, element: collection) }
    let(:path) { "/home/collection/#{collection.id}" }
    let(:headers) { { 'Accept' => 'application/ld+json' } }

    it 'renders the page with its links' do
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('text/html')
      expect(link_hrefs('cite-as')).to eq([doi_url])
    end

    context 'when it asks for plain JSON' do
      let(:headers) { { 'Accept' => 'application/json' } }

      it 'labels the page HTML' do
        expect(response.media_type).to eq('text/html')
      end
    end
  end
end
