# frozen_string_literal: true

module JsonLd
  # Builds a ChemDCAT-AP `ReactionMonitoringDataset` JSON-LD payload for a
  # Chemotion `Reaction` publication.
  #
  # Spec: https://nfdi-de.github.io/chem-dcat-ap/
  # Reference example: tests/data/valid/ReactionMonitoringDataset-001.yaml
  # in https://github.com/nfdi-de/chem-dcat-ap (tag v0.1.0rc3).
  #
  # Per-step (`has_reaction_step`) decomposition is intentionally omitted:
  # Chemotion does not record the activity-level granularity the canonical
  # example uses (input/output entities per sub-activity, has_part chains),
  # so emitting partial step data would misrepresent the source. Top-level
  # `is_about_activity` covers RInChI, materials, products, solvents, yield.
  class ChemDcatApReactionService < BaseJsonLdService
    include ChemDcatApCommon

    class UnsupportedElementTypeError < JsonLd::ChemDcatApService::Error; end
    class MissingMoleculeError < JsonLd::ChemDcatApService::Error; end

    CONTEXT_URL     = JsonLd::ChemDcatApService::CONTEXT_URL
    CONTEXT_VERSION = JsonLd::ChemDcatApService::CONTEXT_VERSION

    CHEMICAL_SUBSTANCE_TERM = JsonLd::ChemDcatApService::CHEMICAL_SUBSTANCE_TERM
    PLANNED_SYNTHESIS_TERM  = { id: 'RXNO:0000329', title: 'planned synthesis' }.freeze
    IDENTIFIER_TERM         = { id: 'IAO:0020000',  title: 'identifier' }.freeze
    STATUS_TERM             = { id: 'SIO:001326',   title: 'status descriptor' }.freeze
    YIELD_TERM              = { id: 'VOC4CAT:0005005', title: 'yield' }.freeze

    ROLE_PREFIX = {
      starting_material: 'StartMat',
      reactant: 'Reactant',
      solvent: 'Solvent',
      product: 'Product',
    }.freeze

    # Range of the ChemicalReaction slot each role is published under.
    ROLE_CLASS = {
      starting_material: 'StartingMaterial',
      reactant: 'Reagent',
      solvent: 'DissolvingSubstance',
      product: 'ChemicalProduct',
    }.freeze

    # Quantity class for each QUDT quantity kind the role samples carry.
    QUANTITY_CLASS = {
      amount_of_substance: 'AmountOfSubstance',
      volume: 'Volume',
      mass: 'Mass',
      density: 'Density',
      concentration: 'Concentration',
      dimensionless: 'MolarEquivalent',
    }.freeze

    # Reaction.duration is free text in Chemotion — in practice always
    # '<n> <unit>(s)' ('16 Hour(s)', '2 Day(s)'); no stored value is an
    # ISO-8601 literal. Convert the known shape, pass a real ISO literal
    # through, and leave anything else to the qualitative fallback.
    DURATION_UNITS = {
      'second' => 'S', 'minute' => 'M', 'hour' => 'H', 'day' => 'D', 'week' => 'W'
    }.freeze
    ISO_DURATION = /\AP(?:\d+[YMWD])*(?:T(?:\d+(?:\.\d+)?[HMS])+)?\z/.freeze

    def self.for(publication)
      new(publication)
    end

    def initialize(publication)
      super()
      @publication = publication
    end

    def call
      unless @publication.element_type == 'Reaction'
        raise UnsupportedElementTypeError,
              "ChemDCAT-AP Reaction service supports Reaction publications only (got #{@publication.element_type})"
      end

      build_dataset
    end

    private

    def build_dataset
      reaction = @publication.element
      doi = @publication.doi
      label = "CRR-#{@publication.id}"

      {
        '@context': CONTEXT_URL,
        '@type': 'ReactionMonitoringDataset',
        id: doi_id(doi&.full_doi),
        other_identifier: [{ '@type': 'Identifier', notation: publication_url(doi&.suffix) }],
        title: ["Dataset for Chemotion Repository synthesis #{label}"],
        description: [reaction_description(reaction)].reject { |s| s.to_s.strip.empty? },
        theme: [{ '@type': 'Concept', preferred_label: ['Science and technology'] }],
        creator: creator_agents(@publication.taggable_data),
        publisher: publisher_agent,
        dataset_distribution: distributions_for(publication_url(doi&.suffix), @publication.rights_data),
        listing_date: iso_timestamp(@publication.published_at || @publication.updated_at),
        modification_date: iso_timestamp(@publication.updated_at),
        landing_page: { id: publication_url(doi&.suffix) },
        is_about_activity: [build_chemical_reaction(reaction, label)],
        was_generated_by: [build_reaction_monitoring(label)],
      }.compact
    end

    # The DOI identifies the dataset about the reaction, not the reaction: a
    # reaction is an event and cannot itself be published. Giving both the
    # DOI merged them into one node typed as both dcat:Dataset and
    # ChemicalReaction. The reaction takes the Chemotion PID instead, as in
    # upstream's ReactionMonitoringDataset-001 example.
    def reaction_id
      pid_url(@publication.id)
    end

    # ReactionMonitoringDataset requires `was_generated_by` (ReactionMonitoring).
    # Chemotion does not record a separate monitoring activity per reaction;
    # emit a minimal stub linking back to the ChemicalReaction so the dataset
    # validates and downstream consumers can navigate the provenance edge.
    def build_reaction_monitoring(label)
      {
        '@type': 'ReactionMonitoring',
        id: "#{doi_id(@publication.doi&.full_doi)}#Monitoring",
        title: ["Reaction monitoring for #{label}"],
        description: ['Synthesis recording captured in the Chemotion ELN'],
        evaluated_activity: [{ id: reaction_id, title: ["Chemotion Repository synthesis #{label}"] }],
      }
    end

    def build_chemical_reaction(reaction, label)
      activity = {
        '@type': 'ChemicalReaction',
        id: reaction_id,
        title: ["Chemotion Repository synthesis #{label}"],
        description: [reaction_description(reaction)].reject { |d| d.to_s.strip.empty? },
        rdf_type: PLANNED_SYNTHESIS_TERM,
        has_qualitative_attribute: qualitative_attributes_from(reaction),
        has_yield: yield_attributes(reaction),
        has_duration: parse_iso_duration(reaction.duration),
      }.merge(role_samples_for(reaction, reaction_id))

      activity.compact.reject { |_, v| v.is_a?(Array) && v.empty? }
    end

    def role_samples_for(reaction, base_id)
      {
        used_starting_material: build_role_samples(reaction.reactions_starting_material_samples,
                                                   :starting_material, base_id),
        used_reactant: build_role_samples(reaction.reactions_reactant_samples, :reactant, base_id),
        used_solvent: build_role_samples(reaction.reactions_solvent_samples, :solvent, base_id),
        generated_product: build_role_samples(reaction.reactions_product_samples, :product, base_id),
      }
    end

    def qualitative_attributes_from(reaction)
      attrs = []
      attrs << identifier_attr('RInChI',          reaction.rinchi_string)   if reaction.rinchi_string.present?
      attrs << identifier_attr('Long-RInChIKey',  reaction.rinchi_long_key) if reaction.rinchi_long_key.present?
      attrs << identifier_attr('Short-RInChIKey', reaction.rinchi_short_key) if reaction.rinchi_short_key.present?
      attrs << identifier_attr('Web-RInChIKey',   reaction.rinchi_web_key) if reaction.rinchi_web_key.present?

      if reaction.status.present?
        attrs << {
          '@type': 'QualitativeAttribute',
          rdf_type: STATUS_TERM,
          title: 'Status',
          value: reaction.status,
          description: 'The status of the reaction',
        }
      end

      duration = duration_attribute(reaction)
      attrs << duration if duration

      attrs
    end

    def identifier_attr(title, value)
      { '@type': 'QualitativeAttribute', rdf_type: IDENTIFIER_TERM, title: title, value: value }
    end

    def build_role_samples(reactions_samples_relation, role, base_id)
      Array(reactions_samples_relation).each_with_index.filter_map do |rxs, idx|
        build_role_sample(rxs, role, idx + 1, base_id)
      end
    end

    def build_role_sample(reactions_sample, role, position, base_id)
      sample = reactions_sample.sample
      return nil unless sample

      slug    = "#{ROLE_PREFIX[role]}-#{position}"
      role_id = "#{base_id}##{slug}"
      title   = "#{slug}: #{sample_display_name(sample)}"

      node = {
        '@type': ROLE_CLASS[role],
        id: role_id,
        title: title,
        rdf_type: CHEMICAL_SUBSTANCE_TERM,
      }

      node.merge!(quantity_blocks_for(sample, reactions_sample, role))
      node[:composed_of] = [build_chemical_entity(sample, role_id)] if sample.molecule

      node.compact.reject { |_, v| v.is_a?(Array) && v.empty? }
    end

    def quantity_blocks_for(sample, reactions_sample, role = nil)
      amount = detected_amount(sample)

      {
        has_amount: amount_block(sample),
        has_volume: amount_block_in(amount, 'l', 'Volume [mL]', :volume, :milliliter),
        has_mass: amount_block_in(amount, 'g', 'Mass [mg]', :mass, :milligram),
        has_density: density_block(sample),
        has_concentration: concentration_block(sample),
        has_molar_equivalent: molar_equivalent_block(reactions_sample, role),
      }.compact
    end

    def amount_block(sample)
      mmol = mol_value(sample)
      return nil unless mmol

      [quantity_block('Amount [mmol]', :amount_of_substance, :millimol, (mmol * 1000.0).round(6))]
    end

    def amount_block_in(amount, unit, title, quantity_kind, qudt_unit)
      return nil unless amount && amount[:unit] == unit && amount[:value]

      [quantity_block(title, quantity_kind, qudt_unit, (amount[:value].to_f * 1000.0).round(6))]
    end

    def density_block(sample)
      return nil unless sample.density.to_f.positive?

      [quantity_block('Density [g/mL]', :density, :gram_per_milliliter, sample.density.to_f)]
    end

    def concentration_block(sample)
      return nil unless sample.molarity_value.to_f.positive?

      [quantity_block('Molarity [M]', :concentration, :mol_per_liter, sample.molarity_value.to_f)]
    end

    # On a product row `equivalent` carries the yield, not a stoichiometric
    # equivalent (see yield_attributes), so it must not be published here.
    # For every other role it is a true molar equivalent — a unitless ratio,
    # which PERCENT would misread by two orders of magnitude.
    def molar_equivalent_block(reactions_sample, role)
      return nil if role == :product

      eq = reactions_sample.equivalent
      return nil unless eq.is_a?(Numeric) && !eq.nan?

      [quantity_block('Molar Equivalent', :dimensionless, :unitless, eq)]
    end

    def quantity_block(title, qk_key, unit_key, value)
      {
        '@type': QUANTITY_CLASS.fetch(qk_key),
        title: title,
        has_quantity_type: QudtUnits::QK[qk_key],
        unit: QudtUnits::UNIT[unit_key],
        value: value,
      }
    end

    def detected_amount(sample)
      return nil unless sample.respond_to?(:detect_amount_type)

      data = sample.detect_amount_type
      return nil unless data && data['value'] && data['unit']

      { value: data['value'], unit: data['unit'] }
    end

    def mol_value(sample)
      return nil unless sample.respond_to?(:amount_mol)

      v = sample.amount_mol
      v.is_a?(Numeric) && !v.nan? ? v : nil
    rescue StandardError
      nil
    end

    def build_chemical_entity(sample, role_id)
      molecule = sample.molecule
      raise MissingMoleculeError, "Sample #{sample.id} has no Molecule attached" unless molecule

      chemical_entity_for(molecule, role_id)
    end

    # Mirrors RepoReaction::Overrides#yield_amount: `equivalent` holds the yield
    # on a product row whenever it is set, and `scheme_yield` is only the
    # fallback. Reading scheme_yield alone dropped the yield for ~97% of
    # published products (663 of 21,269 rows have it).
    def yield_fraction(reactions_sample)
      value = if reactions_sample.equivalent.nil? || reactions_sample.equivalent.zero?
                reactions_sample.scheme_yield
              else
                reactions_sample.equivalent
              end
      value.is_a?(Numeric) && !value.nan? ? value : nil
    end

    def yield_attributes(reaction)
      Array(reaction.reactions_product_samples).filter_map do |rxs|
        fraction = yield_fraction(rxs)
        next nil if fraction.nil?

        percent = (fraction * 100.0).round(2)
        {
          '@type': 'Yield',
          type: YIELD_TERM,
          has_quantity_type: QudtUnits::QK[:dimensionless],
          unit: QudtUnits::UNIT[:percent],
          value: percent,
          title: 'Yield [%]',
        }
      end
    end

    # Duration handling: see DURATION_UNITS / ISO_DURATION above.
    def parse_iso_duration(value)
      return nil if value.blank?

      str = value.to_s.strip
      return str if str.match?(ISO_DURATION)

      match = str.match(/\A(\d+(?:\.\d+)?)\s*(second|minute|hour|day|week)s?(?:\(s\))?\z/i)
      return nil unless match

      amount = match[1].delete_suffix('.0')
      code = DURATION_UNITS[match[2].downcase]
      %w[D W].include?(code) ? "P#{amount}#{code}" : "PT#{amount}#{code}"
    end

    # Durations we cannot express as an xsd:duration are still recorded, as
    # free text, rather than being silently dropped.
    def duration_attribute(reaction)
      raw = reaction.duration
      return nil if raw.blank? || parse_iso_duration(raw).present?

      { '@type': 'QualitativeAttribute', rdf_type: IDENTIFIER_TERM, title: 'Duration', value: raw.to_s.strip,
        description: 'reaction duration as recorded in the Chemotion ELN' }
    end

    def reaction_description(reaction)
      reaction.respond_to?(:plain_text_description) ? reaction.plain_text_description.to_s : ''
    end

    def sample_display_name(sample)
      sample.preferred_label.presence || sample.short_label.presence || sample.name.presence || "S-#{sample.id}"
    end
  end
end
