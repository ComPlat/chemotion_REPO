# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Doi do
  describe '.create_for_analysis!' do
    let(:sample) { create(:sample) }
    let(:analysis) { sample.analyses.first }
    let(:inchikey) { sample.molecule.inchikey }

    def reserve(kind)
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('kind' => kind))
      described_class.create_for_analysis!(analysis)
    end

    it 'uses the ontology term id of the kind' do
      expect(reserve('CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)').suffix)
        .to eq "#{inchikey}/CHMO0000593"
    end

    # a kind without a term id must still name the analysis, not end in '/'
    it 'falls back to "nd" when the analysis has no kind' do
      expect(reserve('').suffix).to eq "#{inchikey}/nd"
    end

    it 'keeps a kind that has no term id' do
      expect(reserve('1HNMR').suffix).to eq "#{inchikey}/1HNMR"
    end

    it 'counts a second analysis of the same kind after the kind' do
      reserve('')
      second = analysis.parent.children.create!(container_type: 'analysis', extended_metadata: {})
      expect(described_class.create_for_analysis!(second).suffix).to eq "#{inchikey}/nd.1"
    end
  end

  describe 'saving an existing DOI' do
    # stored by the pre-fix build_suffix, which dropped a kind without a term id
    let!(:doi) { create(:doi, analysis_type: '1HNMR') }

    before { doi.update_column(:suffix, "#{doi.inchikey}/") } # rubocop:disable Rails/SkipsModelValidations

    it 'keeps the stored suffix when no suffix input changes' do
      doi.update!(minted: true)
      expect(doi.reload.suffix).to eq "#{doi.inchikey}/"
    end

    it 'rebuilds the suffix when an input changes' do
      doi.update!(analysis_count: 1)
      expect(doi.reload.suffix).to eq "#{doi.inchikey}/1HNMR.1"
    end
  end
end
