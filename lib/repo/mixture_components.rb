# frozen_string_literal: true

module Repo
  # The components of a mixture sample, for the read-only components table on the
  # publication, review and embargo pages.
  #
  # component_properties carries a whole copy of each molecule, molfile included, taken
  # when the component was saved; only the fields the table reads are passed on. The
  # molecule is read from its own row so a later curation of it (name, structure image)
  # shows up; the saved copy covers a molecule that is gone.
  module MixtureComponents
    PROPS = %w[
      material_group reference equivalent purity amount_g amount_l amount_mol
      density starting_molarity_value starting_molarity_unit molarity_value molarity_unit
    ].freeze
    MOLECULE_FIELDS = %w[id iupac_name sum_formular molecular_weight molecule_svg_file].freeze

    module_function

    def serialize(sample)
      return [] unless sample&.mixture?

      components = sample.components.sort_by { |component| [component.position.to_i, component.id] }
      molecules = Molecule.with_deleted.where(id: components.map { |c| props_of(c)[:molecule_id] }).index_by(&:id)
      components.map { |component| serialize_component(component, molecules) }
    end

    def serialize_component(component, molecules)
      props = props_of(component)
      molecule = molecules[props[:molecule_id].to_i]&.attributes || props[:molecule] || {}
      {
        id: component.id,
        name: component.name,
        position: component.position,
        molecule: molecule.slice(*MOLECULE_FIELDS),
        **props.slice(*PROPS).symbolize_keys,
      }
    end

    # component_properties is plain jsonb, so read it with indifferent access.
    def props_of(component)
      (component.component_properties || {}).with_indifferent_access
    end
  end
end
