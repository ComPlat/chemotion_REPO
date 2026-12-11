# frozen_string_literal: true

require 'rails_helper'

# A scheme-only reaction, and the products and analyses published under it, hold reserved DOIs
# that are never registered at DataCite. They keep them out of everything they hand out.
RSpec.describe Publication do
  let(:reaction) { create(:reaction) }
  let(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_DC_DOI_REGISTERING,
                         taggable_data: { 'scheme_only' => true, 'doi' => '10.x/old' }, metadata_xml: '<r/>')
  end
  let(:submitter) { create(:person) }
  let(:regular) do
    create(:publication, element_type: 'Reaction', published_by: submitter.id, taggable_data: { 'doi' => '10.x/kept' })
  end

  describe '#public_doi' do
    it 'is nil for a scheme-only publication' do
      expect(publication.public_doi).to be_nil
      expect(regular.public_doi).to eq(regular.doi)
    end
  end

  describe '#public_record' do
    it 'drops the DOI and the DataCite XML that names it' do
      record = publication.public_record

      expect(record['taggable_data']).not_to have_key('doi')
      expect(record).not_to have_key('metadata_xml')
      expect(regular.public_record(viewer: submitter)).to eq(regular)
    end

    it 'keeps the review for its submitter only, without the curation data' do
      review = { 'history' => [{ 'comment' => 'Fix the scheme' }], 'curation' => { 'runs' => [] } }
      publication.update_columns(published_by: submitter.id, review: review) # rubocop:disable Rails/SkipsModelValidations

      expect(publication.public_record(viewer: submitter)['review']).to eq(review.except('curation'))
      expect(publication.public_record(viewer: build(:anonymous))['review']).to eq({})
      expect(publication.public_record['review']).to eq({})
    end
  end

  describe '.not_scheme_only' do
    it 'leaves scheme-only publications out' do
      expect(described_class.not_scheme_only).to include(regular)
      expect(described_class.not_scheme_only).not_to include(publication)
    end
  end

  describe '#transition_from_doi_registering_to_registered!' do
    before { allow(reaction).to receive(:update_publication_tag) }

    it 'records no DOI on the publication or its element' do
      publication.transition_from_doi_registering_to_registered!

      expect(publication.reload.state).to eq(Publication::STATE_DC_DOI_REGISTERED)
      expect(reaction).to have_received(:update_publication_tag).with(hash_excluding(:doi))
    end
  end

  describe '#persit_datacite_metadata_xml!' do
    it 'stores no DataCite record' do
      publication.persit_datacite_metadata_xml!

      expect(publication.reload.metadata_xml).to be_nil
      expect(publication.oai_metadata_xml).to be_nil
    end
  end

  describe '#store_json_ld!' do
    it 'writes no JSON-LD file' do
      expect(publication.store_json_ld!).to be(false)
      expect(publication.json_ld_file_path).to be_blank
    end
  end

  describe 'an analysis published under a scheme-only reaction' do
    let(:analysis) { create(:container, container_type: 'analysis') }

    before do
      create(:publication, element: analysis, parent: publication, taggable_data: { 'scheme_only' => true })
    end

    it 'shows no dataset DOI' do
      expect(analysis.full_doi).to be_nil
      expect(Entities::ContainerEntity.represent(analysis).as_json[:dataset_doi]).to be_nil
    end
  end
end
