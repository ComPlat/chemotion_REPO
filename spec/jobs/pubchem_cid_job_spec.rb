# frozen_string_literal: true

require 'rails_helper'

describe PubchemCidJob, active_job: true do
  let!(:sample) { create(:sample) }
  let!(:molecule) { sample.molecule }
  # The molecule factory already tags the molecule, and with a pubchem_cid, which
  # the job's scope excludes. Clear that tag rather than adding a second one: the
  # job writes to molecule.tag, so a second tag left it updating the first while
  # the expectation read the other.
  let!(:tag) { molecule.tag.tap { |element_tag| element_tag.update!(taggable_data: {}) } }

  context 'when Chemotion::PubchemService raises for a batch' do
    before do
      allow(Chemotion::PubchemService).to receive(:molecule_info_from_inchikeys).and_raise(JSON::ParserError)
      allow(Rails.logger).to receive(:error)
    end

    it 'logs the error and does not raise out of perform' do
      expect { described_class.new.perform(sleep_time: 0) }.not_to raise_error
      expect(Rails.logger).to have_received(:error).at_least(:once)
    end
  end

  context 'when Chemotion::PubchemService returns molecule info' do
    before do
      allow(Chemotion::PubchemService).to receive(:molecule_info_from_inchikeys).and_return(
        [{ inchikey: molecule.inchikey, cid: 12_345, iupac_name: 'water', names: ['water'] }],
      )
    end

    it 'updates the molecule tag with the returned cid' do
      described_class.new.perform(sleep_time: 0)
      expect(tag.reload.taggable_data['pubchem_cid']).to eq 12_345
    end
  end
end
