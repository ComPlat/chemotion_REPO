# frozen_string_literal: true

require 'rails_helper'

describe JsonLd::LlmExtension do
  describe '.sample_ext' do
    subject(:json) { described_class.sample_ext({}, sample, nil) }

    let(:molecule) { build(:molecule, molecular_weight: 100.0) }
    let(:sample) do
      build(:sample, molecule: molecule, target_amount_value: 2.0, target_amount_unit: 'g',
                     real_amount_value: nil, molarity_value: 0.0, density: 0.0, purity: 1.0)
    end

    it 'converts a mass to moles through the molecular weight' do
      expect(json).to include('amount_g' => 2.0, 'amount_mol' => 0.02, 'amount_mmol' => 20.0, 'amount_l' => 0.0)
    end

    it 'prefers the real amount once one is entered' do
      sample.assign_attributes(real_amount_value: 500.0, real_amount_unit: 'mg')

      expect(json['amount_g']).to eq(0.5)
    end

    it 'converts a volume through the molarity' do
      sample.assign_attributes(target_amount_value: 0.01, target_amount_unit: 'l', molarity_value: 2.0)

      expect(json).to include('amount_l' => 0.01, 'amount_mol' => 0.02, 'amount_g' => 2.0)
    end

    it 'converts a volume through the density' do
      sample.assign_attributes(target_amount_value: 0.001, target_amount_unit: 'l', density: 1.5)

      expect(json).to include('amount_g' => 1.5, 'amount_ml' => 1.0)
    end

    # The original divided by them and produced Infinity, which JSON cannot hold.
    it 'survives a zero purity and a molecule without a weight' do
      sample.assign_attributes(purity: 0.0)
      molecule.molecular_weight = nil

      expect { JSON.generate(json) }.not_to raise_error
    end

    # As in the ELN: no weight was being read as 1 g/mol, giving as many moles as grams.
    it 'gives no moles for a molecule without a weight' do
      molecule.molecular_weight = nil

      expect(json).to include('amount_g' => 2.0, 'amount_mol' => 0.0)
    end

    it 'leaves an unset molarity and density unset' do
      sample.assign_attributes(molarity_value: nil, density: nil)

      expect(json).to include('molarity' => nil, 'density' => nil)
    end

    it 'adds the role and equivalent the sample has in the reaction' do
      reaction = create(:reaction)
      saved = create(:sample)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: saved, equivalent: 1.234)

      expect(described_class.sample_ext({}, saved, reaction))
        .to include('rs_type' => 'ReactionsStartingMaterialSample', 'equiv' => 1.23)
    end

    it 'leaves out an equivalent that is not a number' do
      reaction = create(:reaction)
      saved = create(:sample)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: saved, equivalent: Float::NAN)

      expect(described_class.sample_ext({}, saved, reaction)).to include('equiv' => nil)
    end
  end

  describe '.reaction_ext' do
    it 'adds the conditions of the reaction' do
      reaction = build(:reaction, rf_value: '0.5', tlc_solvents: 'EtOAc', duration: '2 Hour(s)')

      expect(described_class.reaction_ext({}, reaction)).to include(
        'rfValue' => '0.5', 'tlcSolvents' => 'EtOAc', 'duration' => '2 Hour(s)', 'reactionStatus' => 'Successful',
      )
    end
  end

  describe '.all_samples' do
    subject(:json) { described_class.all_samples(reaction, sample) }

    let(:reaction) { create(:reaction) }
    let(:sample) { create(:sample) }

    it 'describes a nested substance without a context of its own' do
      expect(json).to include('@type' => 'ChemicalSubstance', '@id' => "_:sample-#{sample.id}",
                              'identifier' => sample.id)
      expect(json).not_to have_key('@context')
      expect(json['hasBioChemEntityPart']).to include(inChIKey: sample.molecule.inchikey)
    end
  end
end
