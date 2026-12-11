# frozen_string_literal: true
require 'json'
require 'open-uri'
require 'nokogiri'

module MetadataJsonld
  extend ActiveSupport::Concern

  REPO_URL = 'https://www.chemotion-repository.net'

  # Delegate to the shared JSON-LD service for common functionality
  def json_ld_service
    @json_ld_service ||= JsonLd::BaseJsonLdService.new
  end

  def json_ld(ext = nil)
    return {} if state != 'completed'

    if element_type == 'Sample'
      json_ld_sample_root(self, true, ext)
    elsif element_type == 'Reaction'
      json_ld_reaction(self, ext)
    elsif element_type == 'Container'
      json_ld_container
    end
  end

  def json_ld_sample_root(pub = self, is_root = true, ext = nil)
    json = json_ld_study(pub, is_root)
    json['about'] = [json_ld_sample(pub, ext, is_root)]
    json
  end

  def json_ld_study(pub = self, is_root = true)
    json = {}
    json['@context'] = json_ld_service.json_ld_context if is_root == true
    json['@type'] = 'Study'
    json['@id'] = json_ld_doi_url(pub)
    json['dct:conformsTo'] = json_ld_service.bioschemas_study_conformance
    json['identifier'] = json_ld_doi_identifier(pub)
    json['name'] = pub.element.respond_to?(:short_label) ? pub.element.short_label : nil
    json['description'] = json_ld_service.json_ld_description_from_quill(pub.element.description)
    json['keywords'] = json_ld_service.generate_keywords(pub) if is_root == true
    json['license'] = json_ld_license(pub)
    json['url'] = "https://www.chemotion-repository.net/inchikey/#{pub.doi.suffix}"
    json['publisher'] = json_ld_service.publisher_info
    json['dateCreated'] = json_ld_service.iso_timestamp(pub.element&.created_at)
    json['dateModified'] = json_ld_service.iso_timestamp(pub.published_at)
    json['datePublished'] = json_ld_service.iso_timestamp(pub.published_at)
    json['author'] = json_ld_service.authors_from_taggable_data(pub.taggable_data)
    json['contributor'] = json_ld_service.json_ld_contributor_from_taggable_data(pub.taggable_data&.dig("contributors"))
    json['citation'] = json_ld_service.citations(pub.element.literatures, pub.element.id)
    json['includedInDataCatalog'] = json_ld_service.data_catalog_info(pub) if is_root == true
    json['distribution'] = json_ld_tree_distribution(pub).presence if is_root == true
    json.compact
  end

  def json_ld_data_catalog(pub = self)
    json_ld_service.data_catalog_info(pub)
  end

  # Delegate to shared service methods
  def json_ld_defined_term_set(name, url, id = nil)
    json_ld_service.json_ld_defined_term_set(name, url, id)
  end

  def json_ld_defined_term(name, alternate_name, url, defined_term_set, id)
    json_ld_service.json_ld_defined_term(name, alternate_name, url, defined_term_set, id)
  end

  def json_ld_person(id, given_name, family_name)
    json_ld_service.json_ld_person(id, given_name, family_name)
  end

  def data_catalog_keywords(pub = self)
    json_ld_service.data_catalog_contributors
  end

  def data_catalog_contributors
    json_ld_service.data_catalog_contributors
  end

  def data_catalog_provider
    json_ld_service.data_catalog_provider
  end

  def conforms_to
    {
      "@id": 'https://bioschemas.org/profiles/Study/0.3-DRAFT',
      "@type": 'CreativeWork'
    }
  end

  def json_ld_sample(pub = self, ext = nil, is_root = true)
    # metadata_xml
    json = {}
    json['@type'] = 'ChemicalSubstance'
    json['@id'] = "#{json_ld_doi_url(pub)}#substance"
    json['dct:conformsTo'] = json_ld_service.conformance_declarations('ChemicalSubstance')
    json['identifier'] = [json_ld_doi_identifier(pub), "CRS-#{pub.id}"]
    json['url'] = "https://www.chemotion-repository.net/inchikey/#{pub.doi.suffix}"
    json['name'] = pub.element.molecule_name&.name
    json['alternateName'] = pub.element.molecule.inchistring
    # json['image'] = element.sample_svg_file
    json['image'] = 'https://www.chemotion-repository.net/images/samples/' + pub.element.sample_svg_file  if pub&.element&.sample_svg_file.present?
    json['description'] = json_ld_service.json_ld_description_from_quill(pub.element.description)
    json['studyDomain'] = 'Chemistry'
    json['studySubject'] = 'Small molecules'
    #json['author'] = json_ld_service.authors_from_taggable_data(pub.taggable_data)
    json['hasBioChemEntityPart'] = json_ld_service.json_ld_molecular_entity(pub.element.molecule, pub.element.molecule_name&.name)
    json['subjectOf'] = json_ld_subjectOf(pub) if is_root == true
    json['isPartOf'] = is_part_of(pub) if pub.parent.present?
    #json_object = JSON.parse(json)
    #JSON.pretty_generate(json_object)

    if ext == 'LLM'
      # From the tree, so a sample's own DOI gives the role it has under its reaction too.
      parent = pub.parent
      reaction = parent&.element_type == 'Reaction' ? parent.element : nil
      json = JsonLd::LlmExtension.sample_ext(json, pub&.element, reaction)
    end

    json
    # formatted_json = JSON.pretty_generate(json)
    # formatted_json
  end

  def json_ld_reaction(pub= self, ext = nil, is_root = true)
    json = {}
    json['@context'] = json_ld_service.json_ld_context if is_root == true
    json['@type'] = 'Study'
    json['@id'] = json_ld_doi_url(pub)
    json['dct:conformsTo'] = json_ld_service.bioschemas_study_conformance
    json['identifier'] = [json_ld_doi_identifier(pub), "CRR-#{pub.id}"]
    json['url'] = "https://www.chemotion-repository.net/inchikey/#{pub.doi.suffix}"
    json['additionalType'] = 'Reaction'
    json['name'] = pub.element.rinchi_short_key
    json['creator'] = json_ld_service.authors_from_taggable_data(pub.taggable_data)
    json['author'] = json['creator']

    json['description'] = json_ld_service.json_ld_description_from_quill(pub.element.description)
    license = json_ld_license(pub)
    json['license'] = license if license
    json['dateCreated'] = json_ld_service.iso_timestamp(pub.element&.created_at || pub.created_at)
    json['dateModified'] = json_ld_service.iso_timestamp(pub.published_at || pub.updated_at)
    json['datePublished'] = json_ld_service.iso_timestamp(pub.published_at)
    json['publisher'] = json_ld_service.publisher_info
    json['provider'] = json['publisher']
    json['keywords'] = reaction_keywords
    json['citation'] = json_ld_service.citations(pub.element.literatures, pub.element.id)
    json['subjectOf'] = json_ld_reaction_has_part(pub, ext, is_root) if is_root == true
    distribution = json_ld_tree_distribution(pub).presence if is_root == true
    json['distribution'] = distribution if distribution

    if ext == 'LLM'
      json = JsonLd::LlmExtension.reaction_ext(json, element)
    end
    json
  end

  def json_ld_embargo
    json = {}
    json['@context'] = 'https://schema.org'
    json['@type'] = 'Study'
    # json['startDate'] = embargo_start_date&.strftime('%Y-%m-%d')
    json
  end

  def json_ld_lab_protocol
    json = {}
    json['@context'] = 'https://schema.org'
    json['@type'] = 'LabProtocol'
    json['@id'] = "https://doi.org/#{doi.full_doi}"
    json
  end

  def json_ld_reaction_has_part(root, ext = nil, is_root = true)
    json = []
    root.children&.each do |pub|
      json.push(json_ld_sample(pub, ext)) if pub.element_type == 'Sample'
      json.push(json_ld_analysis(pub, false)) if pub.element_type == 'Container'
    end
    if ext == 'LLM' && root.element&.samples.present?
      root.element&.samples&.each do |sample|
        next if sample.publication.present? || !sample.collections&.pluck(:id).include?(Collection.public_collection&.id)

        json.push(JsonLd::LlmExtension.all_samples(root.element, sample))
      end
    end

    json
  end

  def json_ld_reaction_has_part_product
  end

  def json_ld_description(desc)
    json_ld_service.json_ld_description_from_quill(desc)
  end

  def json_ld_container
    json_ld_analysis(self, true)
  end

  def json_ld_subjectOf(pub = self)
    arr = []
    # arr.push(json_ld_creative_work(pub))
    pub.children&.each do |ana|
      arr.push(json_ld_analysis(ana, false))
    end
    arr
  end

  def json_ld_analysis(pub = self, root = true)
    json = {}
    json['@context'] = json_ld_service.json_ld_context if root == true
    json['@type'] = 'Dataset'
    json['@id'] = json_ld_doi_url(pub)
    json['identifier'] = [json_ld_doi_identifier(pub), "CRD-#{pub.id}"]
    json['url'] = "https://www.chemotion-repository.net/inchikey/#{pub.doi.suffix}"
    json['dct:conformsTo'] = json_ld_service.conformance_declarations('Dataset')
    json['publisher'] = json_ld_service.publisher_info
    json['license'] = json_ld_license(pub)
    json['name'] = (pub.element.extended_metadata['kind'] || '').split(' | ')&.last if pub&.element&.extended_metadata.present?
    measureInfo = json_ld_service.json_ld_measurement_technique(pub.element.extended_metadata) if pub&.element&.extended_metadata.present?
    variable_measured = json_ld_variable_measured(pub)
    json['measurementTechnique'] = measureInfo if measureInfo.present?
    json['variableMeasured'] = variable_measured if variable_measured.present?
    json['creator'] = json_ld_service.authors_from_taggable_data(pub.taggable_data)
    json['author'] = json['creator']
    json['description'] = json_ld_analysis_description(pub)
    json['dateCreated'] = json_ld_service.iso_timestamp(pub.element&.created_at || pub.created_at)
    json['dateModified'] = json_ld_service.iso_timestamp(pub.published_at || pub.updated_at)
    json['datePublished'] = json_ld_service.iso_timestamp(pub.published_at)
    json['distribution'] = json_ld_distribution(pub).presence
    if root == true
      json['includedInDataCatalog'] = json_ld_service.data_catalog_info(pub)
      json['isPartOf'] = is_part_of(pub)
    end
    json.compact
  end

  # Structured keywords for the reaction Study (replaces the legacy
  # "chemical reaction: structures conditions" string).
  def reaction_keywords
    sio = json_ld_service.json_ld_defined_term_set(
      'Semanticscience Integrated Ontology',
      nil,
      'http://semanticscience.org/ontology/sio.owl'
    )
    [
      json_ld_service.json_ld_defined_term(
        'chemical reaction', nil, nil, sio,
        'http://semanticscience.org/resource/SIO_010345'
      ),
      json_ld_service.json_ld_defined_term('reaction structures and conditions')
    ]
  end

  def json_ld_doi_url(pub = self)
    json_ld_service.doi_url(pub.doi.full_doi)
  end

  def json_ld_doi_identifier(pub = self)
    {
      '@type' => 'PropertyValue',
      'propertyID' => 'https://registry.identifiers.org/registry/doi',
      'value' => "doi:#{pub.doi.full_doi}",
      'url' => json_ld_doi_url(pub),
    }
  end

  # schema.org wants the licence as a URL; rights_data is DataCite-shaped.
  def json_ld_license(pub = self)
    pub.rights_data[:rightsURI].presence
  end

  # Marcel cannot tell JCAMP-DX from binary data; its extension can.
  JCAMP_EXTENSIONS = %w[.jdx .dx .jcamp].freeze

  # One DataDownload per file in the analysis' datasets, pointing at the public
  # download endpoint, which serves files of completed publications only.
  def json_ld_distribution(pub = self, base_url: REPO_URL)
    return [] unless pub.element.is_a?(Container)

    json_ld_data_downloads(pub.element.children.select(:id), base_url)
  end

  # A sample or a reaction holds no files itself: they are in the analyses
  # published with it, anywhere below it in the publication tree. Listing them
  # on the root lets harvesters such as F-UJI find the data a DOI describes.
  def json_ld_tree_distribution(pub = self, base_url: REPO_URL)
    analysis_ids = pub.descendants.where(element_type: 'Container', state: Publication::STATE_COMPLETED)
                      .select(:element_id)
    # Through Container, so a deleted analysis drops out with its datasets.
    analyses = Container.where(id: analysis_ids).select(:id)
    json_ld_data_downloads(Container.where(parent_id: analyses).select(:id), base_url)
  end

  # The files of an analysis, or of every analysis a sample or reaction holds.
  def json_ld_files(pub = self, base_url: REPO_URL)
    return json_ld_distribution(pub, base_url: base_url) if pub.element.is_a?(Container)

    json_ld_tree_distribution(pub, base_url: base_url)
  end

  def json_ld_data_downloads(dataset_ids, base_url)
    Attachment.where(attachable_type: 'Container', attachable_id: dataset_ids).order(:id).map do |att|
      {
        '@type' => 'DataDownload',
        'name' => att.filename,
        'contentUrl' => "#{base_url}/api/v1/public/download/attachment?id=#{att.id}",
        'encodingFormat' => json_ld_encoding_format(att),
        'contentSize' => att.filesize&.to_s,
      }.compact
    end
  end

  def json_ld_encoding_format(att)
    return 'chemical/x-jcamp-dx' if JCAMP_EXTENSIONS.include?(File.extname(att.filename.to_s).downcase)

    att.content_type.presence
  end

  def is_part_of(pub = self)

    json = {}
    if pub.parent.present?
      json = json_ld_reaction(pub.parent, nil, false) if pub.parent.element_type == 'Reaction'
      json = json_ld_sample_root(pub.parent, false) if pub.parent.element_type == 'Sample'
    end
    json
  end

  def json_ld_variable_measured(pub = self)
    json_ld_service.json_ld_variable_measured(pub)
  end

  def json_ld_measurement_technique(pub = self)
    json_ld_service.json_ld_measurement_technique(pub.element.extended_metadata)
  end

  def json_ld_analysis_description(pub)
    json_ld_service.json_ld_analysis_description(pub)
  rescue StandardError => e
    Rails.logger.error ["API call - json_ld_analysis_description:", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
  end



  def json_ld_authors(taggable_data)
    json_ld_service.authors_from_taggable_data(taggable_data)
  end

  def json_ld_contributor(contributor)
    json_ld_service.json_ld_contributor_from_taggable_data(contributor)
  end

  def json_ld_affiliation(aff_id, taggable_data)
    json_ld_service.affiliation_from_taggable_data(aff_id, taggable_data)
  end

  def json_ld_molecular_weight(mol)
    json_ld_service.json_ld_molecular_weight(mol)
  end

  def json_ld_moelcule_entity(element)
    json_ld_service.json_ld_molecular_entity(element.molecule, name: element.molecule_name&.name)
  end
end
