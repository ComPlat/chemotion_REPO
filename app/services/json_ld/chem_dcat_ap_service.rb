# frozen_string_literal: true

module JsonLd
  # Builds a ChemDCAT-AP `SubstanceSampleCharacterizationDataset` JSON-LD payload for a
  # Chemotion `Container` (analysis) publication whose parent is a `Sample`.
  #
  # Spec: https://nfdi-de.github.io/chem-dcat-ap/
  # Vendored context source: project/jsonld/chem_dcat_ap.context.jsonld in
  # https://github.com/nfdi-de/chem-dcat-ap (tag v0.1.0rc3).
  # Reference example: tests/data/valid/SubstanceCharacterizationDataset-001.yaml.
  class ChemDcatApService < BaseJsonLdService
    include ChemDcatApCommon

    class Error < StandardError; end
    class UnsupportedElementTypeError < Error; end
    class MissingMoleculeError < Error; end
    class MissingParentSampleDoiError < Error; end
    class UnsupportedParentElementTypeError < Error; end

    # Stable Chemotion-served URL for the vendored context (file lives under
    # app/services/json_ld/contexts/chem_dcat_ap.context.jsonld; endpoint defined
    # in PublicRepoAPI). Override via env CHEMDCAT_AP_CONTEXT_URL for staging/dev.
    CONTEXT_URL = ENV.fetch(
      'CHEMDCAT_AP_CONTEXT_URL',
      'https://www.chemotion-repository.net/api/v1/public/chemdcat_context',
    ).freeze
    CONTEXT_VERSION = 'v0.1.0rc3'

    CHEMICAL_SUBSTANCE_TERM = { id: 'CHEBI:59999', title: 'chemical substance' }.freeze
    NMR_SPECTROMETER        = { id: 'CHMO:0000613', title: 'NMR spectrometer' }.freeze
    MASS_SPECTROMETER       = { id: 'CHMO:0000470', title: 'mass spectrometer' }.freeze
    IR_SPECTROMETER         = { id: 'CHMO:0000571', title: 'infrared absorption spectrometer' }.freeze
    SOLVENT_TERM            = { id: 'NCIT:C45790', title: 'Solvent' }.freeze

    def self.for(publication)
      new(publication)
    end

    # Element-type dispatcher: returns ChemDCAT-AP JSON-LD for a Container or
    # Reaction publication. Raises Error for unsupported types.
    def self.render(publication)
      case publication.element_type
      when 'Container'
        self.for(publication).call
      when 'Reaction'
        ChemDcatApReactionService.for(publication).call
      else
        raise UnsupportedElementTypeError,
              'ChemDCAT-AP supports Container (analysis) and Reaction publications only ' \
              "(got #{publication.element_type})"
      end
    end

    def initialize(publication)
      super()
      @publication = publication
    end

    def call
      unless @publication.element_type == 'Container'
        raise UnsupportedElementTypeError,
              "ChemDCAT-AP supports Container (analysis) publications only (got #{@publication.element_type})"
      end

      build_dataset
    end

    private

    def build_dataset
      analysis = @publication.element
      doi = @publication.doi
      kind_label = analysis_kind_label(analysis)

      {
        '@context': CONTEXT_URL,
        '@type': 'SubstanceSampleCharacterizationDataset',
        id: doi_id(doi&.full_doi),
        other_identifier: [{ '@type': 'Identifier', notation: publication_url(doi&.suffix) }],
        title: [kind_label || "CRD-#{@publication.id}"].compact,
        description: [json_ld_analysis_description(@publication)].reject { |s| s.to_s.strip.empty? },
        theme: [{ '@type': 'Concept', preferred_label: ['Science and technology'] }],
        creator: creator_agents(@publication.taggable_data),
        publisher: publisher_agent,
        dataset_distribution: distributions_for(publication_url(doi&.suffix), @publication.rights_data),
        listing_date: iso_timestamp(@publication.published_at || @publication.updated_at),
        modification_date: iso_timestamp(@publication.updated_at),
        landing_page: { id: publication_url(doi&.suffix) },
        is_about_entity: [build_substance_sample],
        was_generated_by: [build_characterization_activity(analysis, kind_label)],
      }.compact
    end

    # A SubstanceSampleCharacterizationDataset is about a SubstanceSample, so
    # the analysis must hang off a Sample. Analyses published under a Reaction
    # (494 completed publications) characterise the reaction, not one substance
    # sample, and ChemDCAT-AP models those as a ReactionMonitoringDataset built
    # from the reaction itself — so refuse cleanly rather than mis-serialising.
    def build_substance_sample
      sample_pub = @publication.parent
      sample = sample_pub&.element
      sample_doi = sample_pub&.doi

      unless sample_pub&.element_type == 'Sample' && sample
        raise UnsupportedParentElementTypeError,
              'ChemDCAT-AP SubstanceSampleCharacterizationDataset requires a parent Sample ' \
              "(Container publication #{@publication.id} has a #{sample_pub&.element_type || 'missing'} parent)"
      end

      unless sample_doi
        raise MissingParentSampleDoiError,
              "Container publication #{@publication.id} has no parent Sample with a DOI"
      end

      sample_id = doi_id(sample_doi.full_doi)

      {
        '@type': 'SubstanceSample',
        id: sample_id,
        title: "CRS-#{sample_pub.id}",
        description: sample.description.presence || "The analysed chemical substance sample CRS-#{sample_pub.id}.",
        rdf_type: CHEMICAL_SUBSTANCE_TERM,
        composed_of: [build_chemical_entity(sample.molecule, sample_id)],
      }.compact
    end

    def build_chemical_entity(molecule, sample_id)
      raise MissingMoleculeError, "Sample #{@publication.parent&.element_id} has no Molecule attached" unless molecule

      chemical_entity_for(molecule, sample_id)
    end

    def build_characterization_activity(analysis, kind_label)
      sample_pub = @publication.parent
      sample = sample_pub&.element
      sample_doi = sample_pub&.doi
      doi = @publication.doi

      activity = {
        '@type': 'SubstanceSampleCharacterization',
        id: "#{doi_id(doi&.full_doi)}#X#{analysis.id}",
        title: ["X#{analysis.id}"],
        description: [kind_label].compact,
        rdf_type: characterization_rdf_type(analysis, kind_label),
      }

      if sample && sample_doi
        activity[:evaluated_entity] = [{
          id: doi_id(sample_doi.full_doi),
          title: "CRS-#{sample_pub.id}",
        }]
      end

      agents = agents_from(analysis, sample, kind_label)
      activity[:carried_out_by] = agents if agents.any?

      activity.compact
    end

    # `kind` is 'ONTOLOGY:ID | human readable label'. Without the separator
    # there is no ontology term, only free text (213 analyses hold values such
    # as 'Rf', 'additional', 'no method'), and emitting that as rdf_type would
    # coin a bogus IRI against @vocab.
    def characterization_rdf_type(analysis, kind_label)
      raw = analysis.extended_metadata&.dig('kind').to_s
      return nil unless raw.include?('|')

      term_id = raw.split('|').first&.strip
      return nil if term_id.blank?

      { id: term_id, title: kind_label }.compact
    end

    def agents_from(analysis, sample, kind_label)
      [instrument_agent(analysis, kind_label), solvent_agent(sample)].compact
    end

    def instrument_agent(analysis, kind_label)
      instrument = analysis.extended_metadata&.dig('instrument')
      return nil if instrument.blank?

      agent = {
        '@type': 'Device',
        id: "#{doi_id(@publication.doi&.full_doi)}#Instrument",
        title: instrument,
        description: 'used instrument',
      }
      rdf_type = infer_instrument_rdf_type(kind_label)
      agent[:rdf_type] = rdf_type if rdf_type
      agent
    end

    def solvent_agent(sample)
      solvents = Array(sample&.solvent).filter_map { |s| s['label'] }
      return nil if solvents.empty?

      {
        '@type': 'DissolvingSubstance',
        id: "#{doi_id(@publication.doi&.full_doi)}#Solvent",
        rdf_type: SOLVENT_TERM,
        title: solvents.join(', '),
        description: 'used solvent',
      }
    end

    # Free-text instrument string can not be reliably mapped to a specific
    # ontology term (e.g. NMR:1000371 "AVANCE III HD"); fall back to the
    # technique-class spectrometer term derived from the analysis kind label.
    def infer_instrument_rdf_type(kind_label)
      return nil if kind_label.blank?

      case kind_label
      when /NMR|HSQC|HMBC|COSY|NOESY|ROESY|nuclear magnetic/i then NMR_SPECTROMETER
      when /mass spectr|HRMS|LC[-\s]?MS|GC[-\s]?MS/i           then MASS_SPECTROMETER
      when /infrared|IR\s+spectr|FT[-\s]?IR/i                  then IR_SPECTROMETER
      end
    end

    def analysis_kind_label(analysis)
      raw = analysis.extended_metadata&.dig('kind')
      return nil if raw.blank?

      raw.split('|').last&.strip
    end
  end
end
