# frozen_string_literal: true

module JsonLd
  # Shared building blocks for the ChemDCAT-AP serializers. Both the Container
  # (SubstanceSampleCharacterizationDataset) and Reaction
  # (ReactionMonitoringDataset) services describe compounds with the same
  # ChemicalEntity shape and mint the same doi: identifiers.
  module ChemDcatApCommon
    IDENTIFIER_DESCRIPTIONS = {
      inchikey: 'assigned InChiKey',
      inchi: 'assigned InChi',
      smiles: 'assigned SMILES',
      molecular_formula: 'assigned molecular formula',
      iupac_name: 'Chemotion IUPAC name',
    }.freeze

    IDENTIFIER_CLASSES = {
      inchikey: 'InChIKey',
      inchi: 'InChi',
      smiles: 'SMILES',
      molecular_formula: 'MolecularFormula',
      iupac_name: 'IUPACName',
    }.freeze

    def doi_id(full_doi)
      return nil if full_doi.blank?

      "doi:#{full_doi}"
    end

    # ChemDCAT-AP models `creator` and `publisher` with range Agent (foaf:Agent),
    # whose only required slot is `name` — itself multivalued. The schema.org
    # shape previously emitted here (@type Person/Organization with familyName,
    # givenName, logo, url) uses keys absent from the vendored context, so
    # @vocab coined predicates like .../chemistry/familyName.
    def creator_agents(taggable_data)
      authors_from_taggable_data(taggable_data).filter_map do |person|
        name = person[:name].presence ||
               [person[:givenName], person[:familyName]].compact.join(' ').presence
        next if name.blank?

        { '@type': 'Agent', name: [name] }
      end
    end

    # publisher is single-valued on Dataset, unlike creator.
    def publisher_agent
      name = publisher_info[:name]
      return nil if name.blank?

      { '@type': 'Agent', name: [name] }
    end

    # `licence` is not a slot on Dataset at all — it belongs to Distribution
    # (also Catalogue/DataService). Publishing it at the dataset root invented a
    # predicate and lost the rights data to any conforming reader, so it is
    # carried on a Distribution, which is where the schema puts it.
    def distributions_for(access_url, rights)
      return nil if access_url.blank?

      distribution = { '@type': 'Distribution', access_URL: access_url }
      licence = licence_document(rights)
      distribution[:licence] = licence if licence

      [distribution]
    end

    # LicenseDocument requires `id`; Publication#rights_data resolves the short
    # license label to an SPDX rightsURI, and yields '' for 'No License'.
    def licence_document(rights)
      return nil unless rights.is_a?(Hash)

      uri = rights[:rightsURI].presence
      return nil if uri.blank?

      { '@type': 'LicenseDocument', id: uri, title: rights[:rightsName].presence }.compact
    end

    # @param molecule [Molecule] the compound to describe
    # @param entity_id [String] id of the owning SubstanceSample / role node
    def chemical_entity_for(molecule, entity_id)
      # A role node is already a fragment (<pid>#StartMat-1); an IRI takes
      # only one '#'.
      separator = entity_id.include?('#') ? '_' : '#'
      entity = {
        '@type': 'ChemicalEntity',
        id: "#{entity_id}#{separator}EvaluatedCompound",
        description: "compound assigned to #{entity_id}",
      }

      molecule_identifiers(molecule).each { |key, value| entity[key] = value }

      cas = cas_number(molecule)
      entity[:other_identifier] = [{ '@type': 'Identifier', notation: cas, description: 'CAS Registry Number' }] if cas

      molar_mass = molar_mass_for(molecule)
      entity[:has_molar_mass] = molar_mass if molar_mass

      entity
    end

    def molecule_identifiers(molecule)
      values = {
        inchikey: molecule.inchikey,
        inchi: molecule.inchistring,
        smiles: molecule.cano_smiles,
        molecular_formula: molecule.sum_formular,
        iupac_name: molecule.iupac_name,
      }

      values.each_with_object({}) do |(key, value), acc|
        next if value.blank?

        acc[key] = [{ '@type': IDENTIFIER_CLASSES[key], value: value, description: IDENTIFIER_DESCRIPTIONS[key] }]
      end
    end

    def cas_number(molecule)
      return nil unless molecule.respond_to?(:cas)

      Array(molecule.cas).compact_blank.first
    end

    def molar_mass_for(molecule)
      return nil unless molecule.molecular_weight

      [{
        '@type': 'MolarMass',
        has_quantity_type: QudtUnits::QK[:molar_mass],
        unit: QudtUnits::UNIT[:gram_per_mol],
        value: molecule.molecular_weight,
        description: 'Molar mass as specified in the Chemotion repository.',
      }]
    end
  end
end
