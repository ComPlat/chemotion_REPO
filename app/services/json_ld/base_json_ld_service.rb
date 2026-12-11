# frozen_string_literal: true

module JsonLd
  class BaseJsonLdService
    include Rails.application.routes.url_helpers

    # An unreachable OLS costs a timeout per term not yet in ols_term_lookups, inline in Accept on staging;
    # skip it for a while. Kept per process.
    OLS_RETRY_AFTER = 10.minutes
    OLS_UNREACHABLE = [Timeout::Error, SystemCallError, SocketError].freeze
    cattr_accessor :ols_down_until, instance_writer: false

    # Set once a term is left without its OLS answer because OLS was paused, down or failing;
    # JsonLdFile#store_json_ld! then queues StoreJsonLdJob to build the file again.
    attr_accessor :ols_missed

    def initialize
    end

    # Common JSON-LD structure methods
    def conformance_declarations(type = 'Study')
      case type
      when 'Study'
        [
          {
            "@type": "CreativeWork",
            "@id": "https://bioschemas.org/types/Study/0.3-DRAFT"
          },
          {
            "@type": "CreativeWork",
            "@id": "https://isa-specs.readthedocs.io/en/latest/isamodel.html#investigation"
          }
        ]
      when 'ChemicalSubstance'
        [
          {
            "@type": "CreativeWork",
            "@id": "https://bioschemas.org/profiles/ChemicalSubstance/0.4-RELEASE"
          }
        ]
      when 'Dataset'
        [
          {
            "@type": "CreativeWork",
            "@id": "https://bioschemas.org/profiles/Dataset/1.0-RELEASE"
          }
        ]
      when 'MolecularEntity'
        [
          {
            "@type": "CreativeWork",
            "@id": "https://bioschemas.org/profiles/MolecularEntity/0.5-RELEASE"
          }
        ]
      else
        []
      end
    end

    def publisher_info
      {
        '@type': 'Organization',
        name: 'chemotion-repository',
        logo: 'https://www.chemotion-repository.net/images/repo/Chemotion-V1.png',
        url: 'https://www.chemotion-repository.net'
      }
    end

    def json_ld_context
      {
        '@vocab': 'https://schema.org/',
        dct: 'http://purl.org/dc/terms/'
      }
    end

    def bioschemas_study_conformance
      [conformance_declarations('Study').first]
    end

    def iso_timestamp(value)
      return nil unless value

      if value.respond_to?(:utc)
        value.utc.strftime('%Y-%m-%dT%H:%M:%SZ')
      else
        value.strftime('%Y-%m-%dT00:00:00Z')
      end
    end

    def doi_url(full_doi = nil)
      "https://doi.org/#{full_doi}"
    end

    def publication_url(suffix = nil)
      "https://www.chemotion-repository.net/inchikey/#{suffix}"
    end

    # Persistent Chemotion URL of a publication (the CRS-/CRR-/CRD- number).
    def pid_url(publication_id)
      "https://www.chemotion-repository.net/pid/#{publication_id}"
    end

    # A publication's @id and url: its DOI and DOI-suffix page, or for a scheme-only one, whose
    # reserved DOI is never registered (Publication#public_doi), its persistent Chemotion URL.
    def publication_id_url(publication)
      doi = publication.public_doi
      doi ? doi_url(doi.full_doi) : pid_url(publication.id)
    end

    def publication_page_url(publication)
      doi = publication.public_doi
      doi ? publication_url(doi.suffix) : pid_url(publication.id)
    end

    def json_ld_analysis_description(pub)
      element = pub.element
      return '' unless element&.extended_metadata

      kind_raw = element.extended_metadata['kind'] || ''
      kind = "dataset for #{kind_raw.split('|').last&.strip || ''}\n"
      desc = (element.extended_metadata['description'] || '') + "\n"
      content = element.extended_metadata['content'].nil? ? '' : json_ld_description_from_quill(element.extended_metadata['content'])
      kind + desc + content
    rescue StandardError => e
      Rails.logger.error ["API call - json_ld_analysis_description:", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      kind + desc
    end

    def data_catalog_info(pub = nil)
      {
        '@type': 'DataCatalog',
        '@id': 'https://www.chemotion-repository.net',
        description: 'Repository for samples, reactions and related research data.',
        keywords: generate_keywords(pub),
        name: 'Chemotion Repository',
        provider: data_catalog_provider,
        url: 'https://www.chemotion-repository.net',
        license: 'https://www.gnu.org/licenses/agpl-3.0.en.html',
        contributor: data_catalog_contributors,
        isAccessibleForFree: true
      }
    end

    def data_catalog_provider
      {
        '@type': 'Organization',
        name: 'Karlsruhe Institute of Technology (KIT)',
        url: 'https://www.kit.edu/'
      }
    end

    def data_catalog_contributors
      [
        json_ld_person('0000-0002-1692-6778', 'An', 'Nguyen'),
        json_ld_person('0000-0002-9772-0455', 'Chia-Lin', 'Lin'),
        json_ld_person('0000-0002-5035-7978', 'Felix', 'Bach'),
        json_ld_person('0000-0001-9513-2468', 'Nicole', 'Jung'),
        json_ld_person('0000-0002-9976-4507', 'Pei-Chi', 'Huang'),
        json_ld_person('0000-0002-0487-3947', 'Pierre', 'Tremouilhac'),
        json_ld_person('0000-0003-4845-3191', 'Stefan', 'Braese'),
        json_ld_person('0000-0002-4261-9886', 'Yu-Chieh', 'Huang')
      ]
    end

    def json_ld_person(id, given_name, family_name, email: nil, affiliation: nil)
      json = {
        '@type': 'Person',
        givenName: given_name,
        familyName: family_name,
        '@id': id
      }
      json[:email] = email if email.present?
      json[:affiliation] = affiliation if affiliation.present?
      json
    end

    def json_ld_organization(name, url: nil, identifier: nil)
      json = {
        '@type': 'Organization',
        name: name
      }
      json[:url] = url if url.present?
      json[:identifier] = identifier if identifier.present?
      json
    end

    def json_ld_defined_term_set(name, url = nil, id = nil)
      json = {
        '@type': 'DefinedTermSet',
        name: name
      }
      json[:'@id'] = id if id.present?
      json[:url] = url if url.present?
      json
    end

    def json_ld_defined_term(name, alternate_name = nil, url = nil, defined_term_set = nil, id = nil)
      json = {
        '@type': 'DefinedTerm',
        name: name
      }
      json[:alternateName] = alternate_name if alternate_name.present?
      json[:url] = url if url.present?
      json[:inDefinedTermSet] = defined_term_set if defined_term_set.present?
      json[:'@id'] = id if id.present?
      json
    end

    def json_ld_molecular_weight(mol)
      return nil unless mol&.molecular_weight

      {
        '@type': 'QuantitativeValue',
        value: mol.molecular_weight,
        unitCode: 'g/mol'
      }
    end

    def json_ld_molecular_entity(molecule, name)
      return nil unless molecule

      json = {
        '@type': 'MolecularEntity',
        'dct:conformsTo': conformance_declarations('MolecularEntity'),
        smiles: molecule.cano_smiles,
        inChIKey: molecule.inchikey,
        inChI: molecule.inchistring,
        molecularFormula: molecule.sum_formular
      }

      json[:name] = name if name.present?
      json[:molecularWeight] = json_ld_molecular_weight(molecule) if molecule.molecular_weight
      json[:iupacName] = molecule.iupac_name if molecule.iupac_name.present?
      json[:'@id'] = molecule.inchikey if molecule.inchikey.present?

      json.compact
    end


    def citations(literatures, id)
      json = []
      literatures.each do |lit|
        json.push(citation(lit, id))
      end
      json
    end

    def citation(lit, id)
      json = {}
      json['@type'] = 'CreativeWork'
      bib = lit[:refs] && lit[:refs]['bibtex']
      bb = DataCite::LiteraturePaser.parse_bibtex!(bib, id)
      bb = DataCite::LiteraturePaser.get_metadata(bb, lit[:doi], id) unless bb.class == BibTeX::Entry
      dc_lit = DataCite::LiteraturePaser.report_hash(lit, bb) if bb.class == BibTeX::Entry
      json['name'] = dc_lit[:title] unless dc_lit.blank?
      json['author'] = citation_authors(dc_lit[:author]) unless dc_lit.blank?
      json['url'] = dc_lit[:url] unless dc_lit.blank?
      json
    end

    # Decode LaTeX/BibTeX escapes in a citation author string. For multi-author
    # entries (joined by " and "), return an array of schema.org Person objects.
    def citation_authors(raw)
      return nil if raw.blank?

      decoded = ::LaTeX.decode(raw.to_s)
      return decoded unless decoded.include?(' and ')

      names = BibTeX::Names.parse(decoded)
      return decoded if names.blank? || names.length <= 1

      names.map do |name|
        first = name.first.to_s.strip
        last = [name.prefix.to_s, name.last.to_s].reject(&:empty?).join(' ').strip
        person = { '@type': 'Person' }
        person[:name] = [first, last].reject(&:empty?).join(' ')
        person[:givenName] = first if first.present?
        person[:familyName] = last if last.present?
        person
      end
    rescue StandardError => e
      Rails.logger.error ["citation author parse error:", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      raw
    end

    def authors_from_taggable_data(taggable_data)
      creators = taggable_data&.dig("creators") || []
      creators.map do |author|
        json = {
          '@type': 'Person',
          name: author["name"],
          familyName: author["familyName"],
          givenName: author["givenName"]
        }
        json[:identifier] = author["ORCID"] if author["ORCID"].present?
        json[:affiliation] = affiliation_from_taggable_data(author["affiliationIds"]&.first, taggable_data) if author["affiliationIds"]&.any?
        json
      end
    end

    def affiliation_from_taggable_data(aff_id, taggable_data)
      return nil unless aff_id && taggable_data&.dig("affiliations", aff_id.to_s)

      {
        '@type': 'Organization',
        name: taggable_data["affiliations"][aff_id.to_s]
      }
    end

    def json_ld_contributor_from_taggable_data(contributor_data)
      return nil unless contributor_data.present?

      json = {
        '@type': 'Person',
        name: contributor_data["name"],
        familyName: contributor_data["familyName"],
        givenName: contributor_data["givenName"]
      }
      json[:identifier] = contributor_data["ORCID"] if contributor_data["ORCID"].present?
      json
    end

    # QuillToHtml.convert (the class method) normalises a delta Hash/Mash or a
    # JSON string down to the ops array the converter needs; the instance method
    # takes the ops array only and silently returns "" for anything else.
    # The result goes into a Hash that is serialised as JSON, so it must not be
    # XML-escaped on the way out.
    def json_ld_description_from_quill(desc)
      return "" unless desc.present?

      Nokogiri::HTML(Chemotion::QuillToHtml.convert(desc)).text
    rescue StandardError => e
      Rails.logger.error ["JSON-LD description conversion error:", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      ""
    end

    # One record per generic dataset of an analysis: the dataset klass is the
    # outer PropertyValue and its fields are nested under valueReference, so two
    # datasets no longer flatten into a single field list. The klass ols term
    # repeats when an analysis holds several datasets of the same kind, hence the
    # record position appended to propertyID.
    def json_ld_variable_measured(pub = self)
      analysis = pub.element
      containers = Container.where(parent_id: analysis.id, container_type: 'dataset')
      containers.each_with_object([]) do |container, arr|
        ds = container.dataset
        ols_id = ds&.dataset_klass&.ols_term_id
        next if ds.nil? || ols_id.nil?

        # mcon = Rails.configuration.try(:m)&.dataset&.find { |ss| ss[:ols_term] == ols_id }
        # next if mcon.nil?

        klass = Labimotion::DatasetKlass.find_by(ols_term_id: ols_id)
        properties = json_ld_dataset_properties(ds, klass)
        next if properties.empty?

        arr.push(json_ld_dataset_variable(ds, container, ols_id, arr.length + 1, properties))
      end
    end

    # name stays the ontology label of the dataset klass (it matches propertyID),
    # the dataset name given in the ELN is kept as alternateName so datasets of
    # the same klass ("1H NMR in CDCl3" / "1H NMR in DMSO-d6") stay tellable apart.
    def json_ld_dataset_variable(dataset, container, ols_id, index, properties)
      json = {
        '@type' => 'PropertyValue',
        'name' => dataset.dataset_klass.label,
        'propertyID' => "#{ols_id}_#{index}",
      }
      json['alternateName'] = container.name if container&.name.present?
      json['valueReference'] = properties
      json
    end

    # PropertyValue list of a single dataset, ordered by layer and field position.
    def json_ld_dataset_properties(dataset, klass)
      layers = dataset.properties&.dig('layers') || {}
      sorted_layers = layers.sort_by { |_key, layer| layer['position'] || 0 }
      # con_layers = mcon[:layers].pluck(:identifier)
      # sorted_layers.select! { |key, _layer| con_layers&.include?(key) }
      sorted_layers.flat_map { |key, layer| json_ld_layer_properties(layer, klass, key) }
    end

    def json_ld_layer_properties(layer, klass, key)
      fields = layer['fields'] || []
      sorted_fields = fields.sort_by { |field| field['position'] || 0 }
      sorted_fields.filter_map { |field| json_ld_dataset_property(field, klass, key) }
    end

    def json_ld_dataset_property(field, klass, key)
      # mcon_fields = mcon[:layers].find { |ss| ss[:identifier] == key }&.fetch(:fields, [])&.map { |f| f[:identifier] }
      # return nil unless mcon_fields&.include?(field['field'])

      short_form = get_ols_short_form(field, klass, key)
      val = get_val(field)
      return nil if field['value'].blank? || short_form.blank? || val.blank?

      {
        '@type' => 'PropertyValue',
        'name' => field['label'],
        'propertyID' => short_form,
        'value' => val,
      }
    end

    def json_ld_measurement_technique(extended_metadata)
      return nil unless extended_metadata&.dig('kind')

      term_id = extended_metadata['kind']&.split('|')&.first&.strip
      technique_name = extended_metadata['kind']&.split('|')&.last&.strip

      if ENV['OLS_SERVICE'].present? && term_id.present?
        json_ld_measurement_technique_with_ols(term_id, technique_name)
      else
        json_ld_measurement_technique_simple(technique_name)
      end
    end

    def json_ld_measurement_technique_with_ols(term_id, technique_name)
      res = ols_load_term_info('CHMO', term_id)
      data = OlsTermLookup.terms(res)&.first
      return json_ld_measurement_technique_simple(technique_name.presence || term_id) unless data.is_a?(Hash)

      json = {
        '@type': 'DefinedTerm',
        name: data['label'],
        termCode: data['obo_id']
      }
      json[:'@id'] = data['iri'] if data['iri'].present?
      json[:alternateName] = data['synonyms'] if data['synonyms'].present?
      json[:url] = "https://terminology.nfdi4chem.de/ts/ontologies/#{data['ontology_name']}/terms?iri=#{data['iri']}" if data['ontology_name'] && data['iri'].present?
      json[:inDefinedTermSet] = json_ld_defined_term_set(data['ontology_name'], nil, data['ontology_iri']) if data['ontology_name']
      json
    end

    def json_ld_measurement_technique_simple(technique_name)
      return nil unless technique_name.present?

      {
        '@type': 'DefinedTerm',
        name: technique_name,
        inDefinedTermSet: json_ld_defined_term_set("Chemical Methods Ontology", "http://purl.obolibrary.org/obo/chmo.owl")
      }
    end


    def generate_keywords(_pub = nil)
      sio = json_ld_defined_term_set('Semanticscience Integrated Ontology', nil, 'http://semanticscience.org/ontology/sio.owl')
      ncit = json_ld_defined_term_set('NCI Thesaurus OBO Edition', nil, 'http://purl.obolibrary.org/obo/ncit.owl')

      sample = json_ld_defined_term('sample', nil, nil, sio, 'http://semanticscience.org/resource/SIO_001050')
      reaction = json_ld_defined_term('chemical reaction', nil, nil, sio, 'http://semanticscience.org/resource/SIO_010345')
      analytical_chemistry = json_ld_defined_term('Analytical Chemistry',['Chemistry, Analytical'], nil, ncit, 'http://purl.obolibrary.org/obo/NCIT_C16415')

      [sample, reaction, analytical_chemistry]
    end

    def extract_analysis_keywords(sample, analysis)
      keywords = []
      keywords << analysis.extended_metadata&.dig('kind')&.split('|')&.last&.strip
      keywords << sample.solvent&.map { |s| s['label'] } if sample.solvent.present?
      keywords.flatten.compact.uniq
    end

    # The OLS answer for a term, from ols_term_lookups once it has been looked up.
    def ols_load_term_info(schema, term_id)
      data = OlsTermLookup.data_for(schema, term_id)
      return data if data.present?

      data = ols_fetch_term(schema, term_id) unless ols_down_until&.future?
      # nil only when OLS gave no answer; an answer without the term (a 404) is not retried
      self.ols_missed = true if data.nil?
      OlsTermLookup.remember(schema, term_id, data)
      data
    end

    def ols_fetch_term(schema, term_id)
      protocol = Rails.env.test? ? 'http://' : 'https://'
      link = "#{protocol}#{ENV.fetch('OLS_SERVICE', nil)}/ontologies/#{schema}/terms"
      response = HTTParty.get(link, query: { obo_id: term_id }, open_timeout: 3, read_timeout: 4,
                                    headers: { 'Content-Type' => 'text/json' })
      # OLS answers a term it does not know with 404: an answer, not an outage. Logged, since a wrong
      # OLS_SERVICE path also answers 404 to every term.
      if response.not_found?
        Rails.logger.info("OLS has no #{schema} term #{term_id}")
        return {}
      end

      data = response.parsed_response if response.ok?
      data.is_a?(Hash) ? data : nil
    rescue StandardError => e
      ols_call_failed(e)
    end

    def ols_call_failed(error)
      Rails.logger.error ['OLS API call error:', error.message, *error.backtrace].join($INPUT_RECORD_SEPARATOR)
      self.class.ols_down_until = OLS_RETRY_AFTER.from_now if OLS_UNREACHABLE.any? { |klass| error.is_a?(klass) }
      nil
    end

    def format_date(date, format = :iso8601)
      return nil unless date

      case format
      when :iso8601
        date.iso8601
      when :date_only
        date.strftime('%Y-%m-%d')
      when :datetime
        date.strftime('%Y-%m-%d %H:%M:%S')
      else
        date.to_s
      end
    end

    def get_ols_short_form(field, klass, key)
      short_form = field.fetch('ontology', {}).fetch('short_form', '')
      return short_form if short_form.present?

      klass_prop = klass['properties_release']
      klass_layer = klass_prop['layers'][key]
      klass_field = klass_layer && klass_layer['fields']&.find { |f| f['field'] == field['field'] }
      return klass_field && klass_field['ontology']&.fetch('short_form', '')
    end

    def get_val(field)
      return '' if field.blank?
      case field['type']
      when Labimotion::FieldType::SYSTEM_DEFINED
        unit = Labimotion::Units::FIELDS.find { |o| o[:field] == field['option_layers'] }&.fetch(:units, []).find { |u| u[:key] == field['value_system'] }&.fetch(:label, '')
        "#{field['value']} #{unit}"
      when Labimotion::FieldType::TEXT, Labimotion::FieldType::INTEGER, Labimotion::FieldType::SELECT, Labimotion::FieldType::INTEGER
        field['value']
      else
        ''
      end
    end

    protected

  end
end
