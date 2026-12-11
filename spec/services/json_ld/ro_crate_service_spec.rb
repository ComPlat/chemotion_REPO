# frozen_string_literal: true

require 'rails_helper'

RSpec.describe JsonLd::RoCrateService do
  subject(:descriptor) { described_class.new(publication).generate(attachments: attachments) }

  let(:publication) do
    instance_double(
      Publication,
      id: 42,
      element_type: 'Sample',
      element_id: 7,
      published_at: Time.utc(2026, 5, 1, 10, 0, 0),
      updated_at: Time.utc(2026, 5, 1, 10, 0, 0),
      public_doi: nil,
      rights_data: rights_data,
      taggable_data: {
        'description' => 'Test publication',
        'license' => 'CC BY-SA',
        'creators' => [
          { 'name' => 'Ada Lovelace', 'givenName' => 'Ada', 'familyName' => 'Lovelace' },
        ],
        'affiliations' => {},
      },
    )
  end

  # taggable_data['license'] holds a short label in production, never a URL;
  # Publication#rights_data is what resolves it to an SPDX rightsURI.
  let(:rights_data) do
    {
      schemeURI: 'https://spdx.org/licenses/',
      rightsIdentifierScheme: 'SPDX',
      rightsIdentifier: 'CC-BY-SA-4.0',
      rightsURI: 'http://creativecommons.org/licenses/by-sa/4.0/',
      rightsName: 'Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)',
    }
  end

  let(:attachment) do
    instance_double(
      Attachment,
      id: 33,
      filename: 'spectrum.jdx',
      filesize: 12_345,
      content_type: 'chemical/x-jcamp-dx',
      checksum: 'd41d8cd98f00b204e9800998ecf8427e',
    )
  end

  let(:attachments) do
    [{ attachment: attachment, sample_id: 7, analysis_id: 11, dataset_id: 22 }]
  end

  let(:embedded_payload) do
    { '@context': 'https://schema.org', '@id': 'sample-7', '@type': 'Study', name: 'CRS-7' }
  end

  before do
    allow(JsonLd::PublicationJsonLdService).to receive(:new).with(publication).and_return(
      instance_double(JsonLd::PublicationJsonLdService, generate: embedded_payload),
    )
  end

  it 'declares RO-Crate 1.2 context' do
    expect(descriptor[:@context]).to eq('https://w3id.org/ro/crate/1.2/context')
  end

  it 'includes the metadata file descriptor pointing at the root dataset' do
    md = descriptor[:@graph].find { |e| e[:@id] == 'ro-crate-metadata.json' }
    expect(md).to include(
      '@type': 'CreativeWork',
      conformsTo: { '@id': 'https://w3id.org/ro/crate/1.2' },
      about: { '@id': './' },
    )
  end

  it 'references creators, license, and parts from the root by @id' do
    root = descriptor[:@graph].find { |e| e[:@id] == './' }
    expect(root[:@type]).to eq('Dataset')
    expect(root[:license]).to eq('@id': 'http://creativecommons.org/licenses/by-sa/4.0/')
    expect(root[:creator]).to eq([{ '@id': '#person-ada-lovelace' }])
    expect(root[:hasPart]).to include('@id': 'data/sample_7/analysis_11/dataset_22/spectrum_33.jdx')
    expect(root[:hasPart]).to include('@id': 'sample-7')
  end

  it 'hoists each creator into a top-level Person entity' do
    person = descriptor[:@graph].find { |e| e[:@id] == '#person-ada-lovelace' }
    expect(person).to include('@type': 'Person', givenName: 'Ada', familyName: 'Lovelace')
  end

  it 'hoists the license into a top-level CreativeWork entity' do
    license = descriptor[:@graph].find { |e| e[:@id] == 'http://creativecommons.org/licenses/by-sa/4.0/' }
    expect(license).to include(
      '@type': 'CreativeWork',
      name: 'Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)',
    )
  end

  it 'hoists the publisher into a top-level Organization entity' do
    root = descriptor[:@graph].find { |e| e[:@id] == './' }
    publisher = descriptor[:@graph].find { |e| e[:@id] == root[:publisher][:@id] }
    expect(publisher).to include('@type': 'Organization')
  end

  it 'emits a File entity per attachment with size, mime, and checksum' do
    file = descriptor[:@graph].find { |e| e[:@type] == 'File' }
    expect(file).to include(
      '@id': 'data/sample_7/analysis_11/dataset_22/spectrum_33.jdx',
      name: 'spectrum.jdx',
      contentSize: '12345',
      encodingFormat: 'chemical/x-jcamp-dx',
      md5: 'd41d8cd98f00b204e9800998ecf8427e',
    )
  end

  it 'embeds entities from the schema.org payload graph' do
    expect(descriptor[:@graph].any? { |e| e[:@id] == 'sample-7' }).to be(true)
  end

  it 'omits identifier when no DOI is present' do
    root = descriptor[:@graph].find { |e| e[:@id] == './' }
    expect(root).not_to have_key(:identifier)
  end

  context 'when DOI is present' do
    before do
      doi = instance_double('Doi', full_doi: '10.1234/abc.def')
      allow(publication).to receive(:public_doi).and_return(doi)
    end

    it 'sets identifier to the DOI URL' do
      root = descriptor[:@graph].find { |e| e[:@id] == './' }
      expect(root[:identifier]).to eq('https://doi.org/10.1234/abc.def')
    end
  end

  context 'when a creator has an ORCID' do
    let(:publication) do
      instance_double(
        Publication,
        id: 42,
        element_type: 'Sample',
        element_id: 7,
        published_at: Time.utc(2026, 5, 1, 10, 0, 0),
        updated_at: Time.utc(2026, 5, 1, 10, 0, 0),
        doi: nil,
        rights_data: nil,
        taggable_data: {
          'creators' => [
            { 'name' => 'Ada Lovelace', 'givenName' => 'Ada', 'familyName' => 'Lovelace',
              'ORCID' => '0000-0002-9772-0455' },
          ],
          'affiliations' => {},
        },
      )
    end

    it 'uses the ORCID URI as the Person @id and references it from the root' do
      root = descriptor[:@graph].find { |e| e[:@id] == './' }
      expect(root[:creator]).to eq([{ '@id': 'https://orcid.org/0000-0002-9772-0455' }])

      person = descriptor[:@graph].find { |e| e[:@id] == 'https://orcid.org/0000-0002-9772-0455' }
      expect(person).to include('@type': 'Person', familyName: 'Lovelace')
    end
  end
  # Regression: PublicationJsonLdService returns a flat node object with no
  # '@graph'. Array(hash) splatted it into [key, value] pairs, so ref() indexed
  # an Array with a String and raised TypeError for every real publication —
  # which PublicationZipService swallowed, silently dropping the data package.
  describe 'embedding a payload that has no @graph' do
    it 'embeds the payload as a single node rather than splatting it into pairs' do
      expect { descriptor }.not_to raise_error

      study = descriptor[:@graph].find { |e| e[:@id] == 'sample-7' }
      expect(study).to include('@type': 'Study', name: 'CRS-7')
    end

    it 'references the embedded entity from the root hasPart' do
      root = descriptor[:@graph].find { |e| e[:@id] == './' }
      expect(root[:hasPart]).to include('@id': 'sample-7')
    end

    it 'strips the embedded node-scoped @context so it cannot remap crate terms' do
      study = descriptor[:@graph].find { |e| e[:@id] == 'sample-7' }
      expect(study).not_to have_key(:@context)
      expect(study).not_to have_key('@context')
    end

    it 'never emits a @graph member that is an Array' do
      expect(descriptor[:@graph]).to all(be_a(Hash))
    end
  end

  describe 'license resolution' do
    context 'when the publication carries No License' do
      let(:rights_data) do
        { schemeURI: '', rightsIdentifierScheme: '', rightsIdentifier: '',
          rightsURI: '', rightsName: '' }
      end

      it 'omits the license rather than emitting an unresolvable @id' do
        root = descriptor[:@graph].find { |e| e[:@id] == './' }
        expect(root).not_to have_key(:license)
        expect(descriptor[:@graph].map { |e| e[:@id] }).not_to include('')
      end
    end

    it 'never emits a relative license @id built from the short label' do
      ids = descriptor[:@graph].map { |e| e[:@id] }
      expect(ids).not_to include('CC BY-SA')
    end
  end

  describe 'attachments that never reach the archive' do
    let(:attachments) do
      [{ attachment: attachment, sample_id: 7, analysis_id: 11, dataset_id: 22 },
       { attachment: nameless, sample_id: 7, analysis_id: 11, dataset_id: 23 }]
    end
    let(:nameless) { instance_double(Attachment, filename: nil) }

    it 'does not raise on an attachment with no filename' do
      expect { descriptor }.not_to raise_error
    end

    it 'leaves no hasPart reference without a matching File entity' do
      root = descriptor[:@graph].find { |e| e[:@id] == './' }
      file_ids = descriptor[:@graph].select { |e| e[:@type] == 'File' }.map { |e| e[:@id] }
      part_ids = root[:hasPart].map { |r| r[:@id] }
      dangling = part_ids.select { |id| id.to_s.start_with?('data/') } - file_ids
      expect(dangling).to be_empty
    end
  end

  describe 'the embedded schema.org payload' do
    it 'is generated once per crate, not once per use' do
      service = instance_double(JsonLd::PublicationJsonLdService)
      allow(JsonLd::PublicationJsonLdService).to receive(:new).with(publication).and_return(service)
      expect(service).to receive(:generate).once.and_return(embedded_payload)

      described_class.new(publication).generate(attachments: attachments)
    end
  end
end
