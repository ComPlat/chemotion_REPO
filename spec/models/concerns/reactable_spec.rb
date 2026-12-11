# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Reactable do
  # Numbers mirror the reported reaction: the mixture's own molecule is a placeholder weighing
  # 194.59 g/mol, while the real molar mass lives on its reference component as
  # relative_molecular_weight = 981.12 g/mol.
  let(:placeholder_molecule) { create(:molecule, molecular_weight: 194.59132320000003) }
  let(:product_molecule) { create(:molecule, molecular_weight: 218.2021264) }

  let(:reference_sample) do
    create(
      :sample,
      sample_type: Sample::SAMPLE_TYPE_MIXTURE,
      molecule: placeholder_molecule,
      target_amount_value: 0, target_amount_unit: 'g',
      real_amount_value: 0.9379503653558666, real_amount_unit: 'g',
      purity: 1, molarity_value: 0
    )
  end

  let(:product_sample) do
    create(
      :sample,
      molecule: product_molecule,
      target_amount_value: 0, target_amount_unit: 'g',
      real_amount_value: 0.094, real_amount_unit: 'g',
      purity: 1, molarity_value: 0
    )
  end

  let(:reaction) { create(:reaction) }

  def add_reference_component(relative_molecular_weight: 981.1196290333334, amount_mol: 0.000956)
    properties = {
      'molecule_id' => create(:molecule).id,
      'reference' => true,
      'purity' => 1,
    }
    properties['relative_molecular_weight'] = relative_molecular_weight if relative_molecular_weight
    properties['amount_mol'] = amount_mol if amount_mol
    create(:component, sample: reference_sample, component_properties: properties)
  end

  describe 'Sample#mixture_amount_mmol' do
    before { add_reference_component }

    it 'uses the reference component relative molecular weight, not the placeholder molecule' do
      expect(reference_sample.mixture_amount_mmol(:real)).to be_within(1e-9).of(0.956)
    end

    it 'does not use the placeholder molecule weight' do
      # what the unfixed code returned: 0.93795 g / 194.59 g/mol
      expect(reference_sample.mixture_amount_mmol(:real)).not_to be_within(1e-3).of(4.8201)
    end

    it 'returns the stored value for an amount already in mol, without converting' do
      reference_sample.update!(real_amount_value: 0.5, real_amount_unit: 'mol')
      expect(reference_sample.mixture_amount_mmol(:real)).to eq(500.0)
    end

    it 'returns nil for units convert_to_gram cannot handle for a mixture' do
      reference_sample.update!(real_amount_value: 1.0, real_amount_unit: 'l')
      expect(reference_sample.mixture_amount_mmol(:real)).to be_nil
    end

    it 'returns nil for a non-mixture sample' do
      expect(product_sample.mixture_amount_mmol(:real)).to be_nil
    end
  end

  describe 'Sample#reference_component key handling' do
    it 'finds a reference component whose properties use symbol keys' do
      create(:component, sample: reference_sample, component_properties: {
               molecule_id: create(:molecule).id, reference: true, purity: 1,
               relative_molecular_weight: 981.1196290333334, amount_mol: 0.000956
             })
      reference_sample.reload
      expect(reference_sample.mixture_amount_mmol(:real)).to be_within(1e-9).of(0.956)
    end

    it 'does not treat the string "false" as a reference component' do
      create(:component, sample: reference_sample, component_properties: {
               'molecule_id' => create(:molecule).id, 'reference' => 'false', 'purity' => 1,
               'relative_molecular_weight' => 981.1196290333334
             })
      reference_sample.reload
      expect(reference_sample.reference_component).to be_nil
    end
  end

  describe 'Sample#mixture_amount_mmol without a relative molecular weight' do
    it 'falls back to the reference component amount_mol' do
      add_reference_component(relative_molecular_weight: nil)
      expect(reference_sample.mixture_amount_mmol(:real)).to be_within(1e-9).of(0.956)
    end

    it 'returns nil when the component carries neither, so callers can fall back' do
      add_reference_component(relative_molecular_weight: nil, amount_mol: nil)
      expect(reference_sample.mixture_amount_mmol(:real)).to be_nil
    end
  end

  describe '#update_equivalent with a mixture reference material' do
    let(:product_association) do
      create(:reactions_product_sample, reaction: reaction, sample: product_sample,
                                        reference: false, coefficient: 1, equivalent: 0)
    end

    before do
      add_reference_component
      create(:reactions_starting_material_sample, reaction: reaction, sample: reference_sample,
                                                  reference: true, coefficient: 2, equivalent: 1)
      product_association
    end

    it 'persists the yield the reaction scheme shows' do
      product_association.update_equivalent
      expect(product_association.reload.equivalent).to be_within(1e-9).of(0.9012410782137639)
    end

    it 'does not persist the placeholder-molecule yield' do
      product_association.update_equivalent
      # what the unfixed code persisted, and what the user saw after pressing Save
      expect(product_association.reload.equivalent).not_to be_within(1e-4).of(0.1787485)
    end

    it 'falls back to amount_mmol when the mixture carries no usable component data' do
      reference_sample.components.destroy_all
      reference_sample.reload
      product_association.update_equivalent
      # no mixture data to use, so the old conversion governs -- but never a silent zero
      expect(product_association.reload.equivalent).to be_within(1e-4).of(0.1787485)
    end
  end
end
