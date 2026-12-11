# frozen_string_literal: true

require 'rails_helper'

# The publication, review and embargo pages list a mixture's components. Each component's
# component_properties carries a whole copy of its molecule, molfile included; only the
# fields the components table reads go out.
describe Repo::MixtureComponents do
  describe '.serialize' do
    let(:mixture) { create(:sample, sample_type: Sample::SAMPLE_TYPE_MIXTURE) }
    let(:solid) { create(:molecule, iupac_name: 'benzoic acid', molecular_weight: 122.12) }
    let(:liquid) { create(:molecule, iupac_name: 'ethanol', molecular_weight: 46.07) }

    def add_component(molecule, position:, **props)
      create(:component, sample: mixture, name: molecule.iupac_name, position: position,
                         component_properties: {
                           'molecule_id' => molecule.id,
                           'molecule' => molecule.attributes,
                           **props.stringify_keys,
                         })
    end

    before do
      add_component(liquid, position: 1, material_group: 'liquid', equivalent: 2.5, amount_l: 0.001)
      add_component(solid, position: 0, material_group: 'solid', reference: true, equivalent: 1, amount_g: 0.5)
      mixture.reload
    end

    it 'lists the components by position' do
      names = described_class.serialize(mixture).pluck(:name)

      expect(names).to eq(['benzoic acid', 'ethanol'])
    end

    it 'passes on the amounts and the ratio' do
      reference = described_class.serialize(mixture).first

      expect(reference).to include(material_group: 'solid', reference: true, equivalent: 1, amount_g: 0.5)
    end

    it 'leaves out the molfile and the rest of the saved molecule copy' do
      molecule = described_class.serialize(mixture).first[:molecule]

      expect(molecule.keys).to match_array(%w[id iupac_name sum_formular molecular_weight molecule_svg_file])
    end

    it 'reads the molecule from its own row rather than the saved copy' do
      solid.update_columns(iupac_name: 'curated name') # rubocop:disable Rails/SkipsModelValidations

      molecule = described_class.serialize(mixture).first[:molecule]

      expect(molecule['iupac_name']).to eq('curated name')
    end

    it 'passes on the stock and the total concentration of a solution' do
      solution = add_component(liquid, position: 2, material_group: 'liquid', density: 0,
                                       starting_molarity_value: 2, starting_molarity_unit: 'M',
                                       molarity_value: 0.5, molarity_unit: 'M')
      mixture.reload

      row = described_class.serialize(mixture).find { |c| c[:id] == solution.id }

      expect(row).to include(starting_molarity_value: 2, starting_molarity_unit: 'M',
                             molarity_value: 0.5, molarity_unit: 'M')
    end

    it 'falls back to the saved copy of a molecule that is gone' do
      Molecule.connection.execute("DELETE FROM molecules WHERE id = #{solid.id}")

      molecule = described_class.serialize(mixture).first[:molecule]

      expect(molecule).to include('id' => solid.id, 'iupac_name' => 'benzoic acid')
      expect(molecule).not_to have_key('molfile')
    end

    it 'returns nothing for a sample that is not a mixture' do
      expect(described_class.serialize(create(:sample))).to eq([])
    end
  end
end
