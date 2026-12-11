# frozen_string_literal: true

require 'rails_helper'

# A decoupled sample keeps its molar mass and formula on itself; its molecule
# is a placeholder without them (#441).
describe Repo::FetchHandler, '.get_reaction_table' do
  let(:user) { create(:person) }
  let(:reaction) { create(:reaction, creator: user) }
  # like the DECOUPLED molecule: no molar mass, no formula (creating one without
  # a formula fails on its molecule names, so clear them afterwards)
  let(:placeholder) do
    create(:molecule).tap { |m| m.update!(inchikey: 'DECOUPLED', molecular_weight: nil, sum_formular: nil) }
  end
  let(:starting_material) do
    create(:sample, creator: user, real_amount_value: 0.1462, real_amount_unit: 'g', molarity_value: nil)
  end
  let(:product) do
    create(:sample, creator: user, molecule: placeholder, decoupled: true, molecular_mass: molar_mass,
                    sum_formula: 'C49H69N6O8P3PdS4CdF12', real_amount_value: 0.0884, real_amount_unit: 'g',
                    molarity_value: nil)
  end
  let(:molar_mass) { 1538.1 }

  before do
    ReactionsStartingMaterialSample.create!(reaction: reaction, sample: starting_material, reference: true,
                                            equivalent: 1.0)
    ReactionsProductSample.create!(reaction: reaction, sample: product, equivalent: 0.575)
  end

  def row(sample)
    described_class.get_reaction_table(reaction.id).find { |r| r['short_label'] == sample.short_label }
  end

  it 'converts a decoupled sample with its own molar mass' do
    expect(row(product)['amount_mol']).to be_within(1e-9).of(0.0884 / 1538.1)
  end

  it 'shows the formula of a decoupled sample' do
    expect(row(product)['sum_formular']).to eq('C49H69N6O8P3PdS4CdF12')
  end

  it 'still converts a sample with a structure with its molecule' do
    molecule = starting_material.molecule
    expect(row(starting_material)).to include(
      'sum_formular' => molecule.sum_formular,
      'amount_mol' => be_within(1e-9).of(0.1462 / molecule.molecular_weight),
    )
  end

  context 'when the decoupled sample has no molar mass' do
    let(:molar_mass) { 0 }

    it 'leaves the amount in mol empty instead of repeating the mass' do
      expect(row(product)).to include('amount_g' => 0.0884, 'amount_mol' => nil)
    end
  end
end
