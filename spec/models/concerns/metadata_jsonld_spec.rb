# frozen_string_literal: true

require 'rails_helper'

describe MetadataJsonld do
  let(:doi_url) { "https://doi.org/#{publication.doi.full_doi}" }

  describe '#json_ld_doi_identifier' do
    let(:publication) { create(:publication) }

    it 'describes the DOI as a resolvable PropertyValue' do
      expect(publication.json_ld_doi_identifier).to include(
        '@type' => 'PropertyValue',
        'value' => "doi:#{publication.doi.full_doi}",
        'url' => doi_url,
      )
    end
  end

  describe '#json_ld_license' do
    let(:publication) { create(:publication, taggable_data: { 'license' => license }) }

    context 'with a licence' do
      let(:license) { 'CC BY' }

      it { expect(publication.json_ld_license).to eq(publication.rights_data[:rightsURI]) }
    end

    context 'without a licence' do
      let(:license) { 'No License' }

      it { expect(publication.json_ld_license).to be_nil }
    end
  end

  describe '#json_ld_analysis' do
    subject(:json) { publication.json_ld_analysis(publication, false) }

    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let(:attachment) { create(:attachment, attachable: dataset) }
    let(:publication) { create(:publication, element: analysis) }

    it 'is identified by its DOI URL' do
      expect(json['@id']).to eq(doi_url)
      expect(json['identifier'].first['url']).to eq(doi_url)
    end

    it 'links its licence by URL' do
      expect(json['license']).to eq(publication.rights_data[:rightsURI])
    end

    it 'lists each dataset file as a public DataDownload' do
      attachment
      expect(json['distribution']).to contain_exactly(
        hash_including(
          '@type' => 'DataDownload',
          'name' => attachment.filename,
          'contentUrl' => "https://www.chemotion-repository.net/api/v1/public/download/attachment?id=#{attachment.id}",
        ),
      )
    end

    it 'types JCAMP-DX files, which Marcel cannot tell from binary data' do
      # Saved as .txt: a .jdx triggers the spectrum conversion callbacks.
      create(:attachment, attachable: dataset)
        .update_columns(filename: '111.edit.jdx', content_type: 'application/octet-stream') # rubocop:disable Rails/SkipsModelValidations

      expect(json['distribution'].pluck('encodingFormat')).to eq(['chemical/x-jcamp-dx'])
    end

    it 'has no distribution without files' do
      dataset
      expect(json).not_to have_key('distribution')
    end
  end

  describe 'the files of a reaction' do
    let(:publication) { create(:publication, element_type: 'Reaction') }
    let(:sample_pub) { create(:publication, element_type: 'Sample', parent: publication) }
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let!(:attachment) { create(:attachment, attachable: dataset) }

    before do
      create(:publication, element: analysis, parent: sample_pub)
      # Its parts are described elsewhere, and call OLS.
      allow(publication).to receive(:json_ld_reaction_has_part).and_return([])
    end

    it 'lists the files of the analyses published with it' do
      urls = publication.json_ld_reaction(publication, nil, true)['distribution'].pluck('contentUrl')

      expect(urls).to eq(["https://www.chemotion-repository.net/api/v1/public/download/attachment?id=#{attachment.id}"])
    end

    it 'leaves out analyses that are not published' do
      Publication.where(element: analysis).update_all(state: Publication::STATE_PENDING) # rubocop:disable Rails/SkipsModelValidations

      expect(publication.json_ld_reaction(publication, nil, true)).not_to have_key('distribution')
    end

    it 'leaves out the files of a deleted analysis' do
      # Its datasets are left behind.
      analysis.update_columns(deleted_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

      expect(publication.json_ld_reaction(publication, nil, true)).not_to have_key('distribution')
    end
  end

  # download_json?extension=LLM raised NameError once Metadata::Jsonldllm was deleted.
  describe 'a reaction with the LLM extension' do
    let(:publication) { create(:publication, element_type: 'Reaction') }

    before { allow(publication).to receive(:json_ld_reaction_has_part).and_return([]) }

    it 'adds the conditions of the reaction' do
      json = publication.json_ld_reaction(publication, 'LLM', true)

      expect(json).to include('rfValue' => publication.element.rf_value, 'reactionStatus' => publication.element.status)
    end

    it 'leaves them out otherwise' do
      expect(publication.json_ld_reaction(publication, nil, true)).not_to have_key('rfValue')
    end
  end

  describe 'the samples of a reaction with the LLM extension' do
    let(:publication) { create(:publication, element_type: 'Reaction') }
    let(:reaction) { publication.element }
    let(:public_collection) { create(:collection) }
    let(:published) { create(:sample, target_amount_value: 2.0, target_amount_unit: 'g') }
    let(:unpublished) { create(:sample, target_amount_value: 3.0, target_amount_unit: 'g') }
    let(:parts) { publication.json_ld_reaction_has_part(publication, 'LLM') }

    before do
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: published, equivalent: 1.0)
      ReactionsProductSample.create!(reaction: reaction, sample: unpublished)
      create(:publication, element: published, parent: publication)
      CollectionsSample.create!(collection: public_collection, sample: unpublished)
      allow(Collection).to receive(:public_collection).and_return(public_collection)
    end

    it 'adds the amounts and role of a published sample' do
      expect(parts).to include(a_hash_including('amount_g' => 2.0, 'rs_type' => 'ReactionsStartingMaterialSample'))
    end

    it 'nests an unpublished sample of the public collection' do
      expect(parts).to include(a_hash_including('@id' => "_:sample-#{unpublished.id}", 'amount_g' => 3.0))
    end
  end

  describe 'the files of a sample' do
    let(:publication) { create(:publication, element_type: 'Sample') }
    let(:analysis) { create(:container, container_type: 'analysis') }
    let(:dataset) { create(:container, container_type: 'dataset', parent: analysis) }
    let!(:attachment) { create(:attachment, attachable: dataset) }

    before do
      create(:publication, element: analysis, parent: publication)
      # Its sample part calls OLS.
      allow(publication).to receive(:json_ld_sample).and_return({})
    end

    it 'lists them on the root' do
      expect(publication.json_ld_sample_root(publication, true)['distribution'].pluck('name'))
        .to eq([attachment.filename])
    end

    it 'leaves them off a nested record' do
      expect(publication.json_ld_sample_root(publication, false)).not_to have_key('distribution')
    end
  end

  describe '#json_ld_reaction' do
    let(:publication) do
      create(:publication, element_type: 'Reaction', taggable_data: { 'license' => 'No License' })
    end

    it 'leaves out a missing licence' do
      expect(publication.json_ld_reaction(publication, nil, false)).not_to have_key('license')
    end
  end

  describe '#json_ld_sample' do
    let(:publication) { create(:publication, element_type: 'Sample') }

    it 'gives the substance an IRI apart from the study about it' do
      json = publication.json_ld_sample(publication, nil, false)

      expect(json['@id']).to eq("#{doi_url}#substance")
    end
  end

  # download_json?extension=LLM on a sample DOI used to return the plain record.
  describe 'a sample with the LLM extension' do
    let(:publication) { create(:publication, element_type: 'Sample') }

    before { publication.element.update!(target_amount_value: 2.0, target_amount_unit: 'g') }

    it 'adds the amounts of the substance' do
      expect(publication.json_ld('LLM')['about'].first).to include('amount_g' => 2.0)
    end

    it 'leaves them out otherwise' do
      expect(publication.json_ld['about'].first).not_to have_key('amount_g')
    end

    it 'adds the role the sample has in the reaction it was published with' do
      reaction_publication = create(:publication, element_type: 'Reaction')
      ReactionsProductSample.create!(reaction: reaction_publication.element, sample: publication.element)
      publication.update!(parent: reaction_publication)

      expect(publication.json_ld('LLM')['about'].first).to include('rs_type' => 'ReactionsProductSample')
    end
  end
end
