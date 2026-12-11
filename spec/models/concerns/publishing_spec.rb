# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Publishing do
  # A reserved DOI encodes the element's structure, so editing the structure
  # invalidates it. #check_doi releases the stale reservation on every save and,
  # for an element that a publication depends on, reserves a replacement.
  describe '#check_doi' do
    let(:sample) { create(:sample) }
    let(:new_molecule) { create(:molecule) }

    def reserved_doi_tag(element)
      (element.reload.tag.taggable_data || {})['reserved_doi']
    end

    context 'when a draft sample changes structure' do
      let!(:doi) { Doi.create_for_element!(sample) }

      before do
        sample.tag.update!(taggable_data: { 'reserved_doi' => doi.full_doi })
        sample.reload.update!(molecule: new_molecule)
      end

      it 'releases the reservation' do
        # `has_one :doi, as: :doiable` autosaves the owner back onto the row on
        # after_save, so the release only sticks if the association is reset
        expect(doi.reload.doiable).to be_nil
        expect(sample.reload.doi).to be_nil
      end

      it 'drops the reserved_doi tag' do
        expect(reserved_doi_tag(sample)).to be_nil
      end

      it 'does not reserve a replacement -- submission does that' do
        expect(Doi.where(inchikey: new_molecule.inchikey)).to be_empty
      end
    end

    context 'when a published sample changes structure' do
      let!(:doi) { Doi.create_for_element!(sample) }
      let!(:analysis) { sample.analyses.first }
      let!(:analysis_doi) { Doi.create_for_analysis!(analysis) }
      let!(:publication) { create(:publication, element: sample, doi: doi, state: 'accepted') }
      let!(:analysis_publication) do
        create(:publication, element: analysis, doi: analysis_doi, state: 'accepted', parent: publication)
      end

      before { sample.reload.update!(molecule: new_molecule) }

      it 'reserves a replacement on the new structure' do
        expect(sample.reload.doi.inchikey).to eq new_molecule.inchikey
      end

      it 'repoints the publication at the replacement' do
        # the whole point: publications.doi_id must not be left on an orphan,
        # or the element renders with no DOI at all
        expect(publication.reload.doi_id).to eq sample.reload.doi.id
        expect(publication.doi.inchikey).to eq new_molecule.inchikey
      end

      it 'releases the stale reservation' do
        expect(doi.reload.doiable).to be_nil
      end

      it 'restores the reserved_doi tag' do
        expect(reserved_doi_tag(sample)).to eq sample.reload.doi.full_doi
      end

      it 'moves the analyses onto the new key' do
        expect(analysis.reload.doi.inchikey).to eq new_molecule.inchikey
      end

      it 'repoints the analysis publication too' do
        expect(analysis_publication.reload.doi_id).to eq analysis.reload.doi.id
      end
    end

    context 'when the reservation is already registered at DataCite' do
      let!(:doi) { Doi.create_for_element!(sample) }

      before do
        doi.update!(minted: true, minted_at: Time.current)
        sample.reload.update!(molecule: new_molecule)
      end

      it 'leaves the DOI attached' do
        expect(doi.reload.doiable).to eq sample
      end
    end

    context 'when the publication is completed' do
      let!(:doi) { Doi.create_for_element!(sample) }
      let!(:publication) { create(:publication, element: sample, doi: doi, state: 'completed') }

      before { sample.reload.update!(molecule: new_molecule) }

      it 'does not reserve a replacement for a frozen submission' do
        expect(publication.reload.doi_id).to eq doi.id
      end
    end
  end

  describe '#reserve_suffix' do
    let(:sample) { create(:sample) }

    it 'keeps a reservation that still matches the structure' do
      doi = Doi.create_for_element!(sample)
      expect(sample.reload.reserve_suffix).to eq doi
    end

    it 'reserves a new one when the structure moved' do
      Doi.create_for_element!(sample)
      sample.update_column(:molecule_id, create(:molecule).id) # rubocop:disable Rails/SkipsModelValidations

      expect(sample.reload.reserve_suffix.inchikey).to eq sample.reload.molecule.inchikey
    end
  end
end
