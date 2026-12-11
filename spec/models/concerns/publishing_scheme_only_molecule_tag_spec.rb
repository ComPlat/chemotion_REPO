# frozen_string_literal: true

require 'rails_helper'

# A product published with a scheme-only reaction gets a DOI that is never
# registered. The molecule must not pick it up as its Chemotion DOI or flag it
# as published here first, which would link every page of the molecule to it.
describe Publishing do
  describe '#update_publication_tag' do
    let(:sample) { create(:sample) }
    let(:molecule_tag) { sample.molecule.tag.reload.taggable_data || {} }

    before do
      sample.tag.update!(taggable_data: (sample.tag.taggable_data || {}).merge('publication' => {}))
      create(:publication, element: sample, element_type: 'Sample', state: Publication::STATE_DC_DOI_REGISTERING,
                           taggable_data: { 'scheme_only' => scheme_only })
      sample.reload.update_publication_tag(doi: '10.5072/ABC', chem_first: DateTime.now, doi_reg_at: DateTime.now)
    end

    context 'when the sample is a product of a scheme-only reaction' do
      let(:scheme_only) { true }

      it 'leaves the molecule alone' do
        expect(molecule_tag.dig('chemotion', 'doi')).to be_nil
        expect(molecule_tag.dig('chemotion', 'chemotion_first')).to be_nil
      end

      it 'still records the DOI on the sample' do
        expect(sample.tag.reload.taggable_data.dig('publication', 'doi')).to eq('10.5072/ABC')
      end
    end

    context 'when the sample is a regular submission' do
      let(:scheme_only) { false }

      it 'records the DOI on the molecule' do
        expect(molecule_tag.dig('chemotion', 'doi')).to eq('10.5072/ABC')
        expect(molecule_tag.dig('chemotion', 'chemotion_first')).to be_present
      end
    end
  end
end
