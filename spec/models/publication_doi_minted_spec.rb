# frozen_string_literal: true

require 'rails_helper'

# Nothing used to flag a DOI as minted after DataCite minted it, so #doi_registered?
# never protected one, and publications:mint_concept_dois could not tell a concept DOI
# the pipeline had minted from one still waiting.
RSpec.describe Publication do
  let(:mds) { instance_double(Repo::Datacite::Mds, doi_prefix: '10.5072', doi_domain: 'example.org') }
  let(:ok) { Net::HTTPCreated.new('1.1', '201', 'Created') }
  let(:publication) do
    create(:publication, element_type: 'Sample', state: Publication::STATE_DC_DOI_REGISTERING)
  end
  let(:concept) { Concept.create_for_doi!(publication.doi) }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true', 'PUBLISH_MODE' => publish_mode))
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    allow(mds).to receive(:mint).and_return(ok)
    publication.update!(concept: concept)
    publication.doi.update!(doiable: publication.element)
    # what a submitted sample carries, and what the transition writes the DOI into
    publication.element.tag.update!(taggable_data: { 'publication' => {} })
  end

  context 'when DataCite minted the DOIs' do
    let(:publish_mode) { 'production' }

    it 'flags the version DOI and the concept DOI as minted', :aggregate_failures do
      publication.transition_from_doi_registering_to_registered!

      expect(publication.doi.reload).to have_attributes(minted: true)
      expect(publication.doi.minted_at).to be_present
      expect(concept.doi.reload).to have_attributes(minted: true)
      expect(publication.element.reload.doi_registered?).to be(true)
    end
  end

  context 'when DataCite is not called' do
    let(:publish_mode) { 'staging' }

    it 'leaves both DOIs unminted', :aggregate_failures do
      publication.transition_from_doi_registering_to_registered!

      expect(mds).not_to have_received(:mint)
      expect(publication.doi.reload.minted_at).to be_nil
      expect(concept.doi.reload.minted_at).to be_nil
    end
  end
end
