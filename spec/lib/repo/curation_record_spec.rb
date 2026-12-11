# frozen_string_literal: true

require 'rails_helper'

# The curation export converts amounts like the reaction table, so a decoupled
# sample must use its own molar mass there too (#441).
describe Repo::CurationRecord do
  let(:user) { create(:person) }
  let(:reaction) { create(:reaction, creator: user) }
  let(:publication) do
    create(:publication, element: reaction, state: Publication::STATE_PENDING, published_by: user.id)
  end
  # like the DECOUPLED molecule: no molar mass, no formula (creating one without
  # a formula fails on its molecule names, so clear them afterwards)
  let(:placeholder) do
    create(:molecule).tap { |m| m.update!(inchikey: 'DECOUPLED', molecular_weight: nil, sum_formular: nil) }
  end
  let(:product) do
    create(:sample, creator: user, molecule: placeholder, decoupled: true, molecular_mass: molar_mass,
                    sum_formula: 'C49H69N6O8P3PdS4CdF12', real_amount_value: 0.0884, real_amount_unit: 'g',
                    molarity_value: nil)
  end
  let(:molar_mass) { 1538.1 }

  before { ReactionsProductSample.create!(reaction: reaction, sample: product) }

  def product_row
    described_class.new(publication, 'record-1').to_h['scheme'].first
  end

  it 'converts a decoupled sample with its own molar mass' do
    expect(product_row).to include(
      'formula' => 'C49H69N6O8P3PdS4CdF12',
      'amount_mol' => be_within(1e-9).of(0.0884 / 1538.1),
    )
  end

  context 'when the decoupled sample has no molar mass' do
    let(:molar_mass) { 0 }

    it 'leaves the amount in mol empty instead of repeating the mass' do
      expect(product_row).to include('amount_g' => 0.0884, 'amount_mol' => nil)
    end
  end
end
