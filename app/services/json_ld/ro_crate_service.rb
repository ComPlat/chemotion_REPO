# frozen_string_literal: true

module JsonLd
  # RO-Crate 1.2 metadata generator for Chemotion publications.
  # Produces the `ro-crate-metadata.json` descriptor by reusing the schema.org
  # payload from PublicationJsonLdService and wrapping it in an RO-Crate
  # @graph alongside the Root Data Entity and File entities for attachments.
  #
  # Spec: https://www.researchobject.org/ro-crate/1.2/
  class RoCrateService < BaseJsonLdService
    RO_CRATE_CONTEXT = 'https://w3id.org/ro/crate/1.2/context'
    RO_CRATE_CONFORMS_TO = 'https://w3id.org/ro/crate/1.2'
    LICENSE_NAMES = {
      'https://creativecommons.org/licenses/by/4.0/' => 'Creative Commons Attribution 4.0 International',
    }.freeze

    def initialize(publication)
      super()
      @publication = publication
    end

    def generate(attachments: [])
      @entities = {}
      @paths = JsonLd::AttachmentPath.assign(attachments)
      graph = [
        metadata_file_descriptor,
        root_data_entity(attachments),
        *file_entities(attachments),
        *@entities.values, # contextual entities (Person/Organization/License)
        *embedded_schema_org_graph,
      ].compact
      {
        '@context': RO_CRATE_CONTEXT,
        '@graph': graph,
      }
    end

    private

    attr_reader :publication

    def metadata_file_descriptor
      {
        '@type': 'CreativeWork',
        '@id': 'ro-crate-metadata.json',
        conformsTo: { '@id': RO_CRATE_CONFORMS_TO },
        about: { '@id': './' },
      }
    end

    def root_data_entity(attachments)
      taggable = publication.respond_to?(:taggable_data) ? publication.taggable_data : nil
      json = {
        '@type': 'Dataset',
        '@id': './',
        name: root_name,
        description: root_description,
        datePublished: published_date,
        license: license_ref,
        publisher: register_organization(publisher_info),
        creator: creator_refs(taggable),
        identifier: identifier_url,
        hasPart: file_refs(attachments) + schema_org_refs,
      }
      json.compact
    end

    # Only attachments that actually reach the archive are described, so
    # hasPart never references an entity that is missing from the crate.
    def packaged_attachments(attachments)
      attachments.select { |info| @paths.key?(info) }
    end

    def file_entities(attachments)
      packaged_attachments(attachments).map { |info| file_entity(info) }
    end

    def file_entity(info)
      attachment = info[:attachment]

      {
        '@type': 'File',
        '@id': zip_path_for(info),
        name: attachment.filename,
        contentSize: attachment.respond_to?(:filesize) ? attachment.filesize.to_s : nil,
        encodingFormat: attachment.respond_to?(:content_type) ? attachment.content_type : nil,
        # Attachment#checksum reads Shrine's 'md5' metadata, so it must not be
        # published under the sha256 key: a verifier would report corruption.
        md5: attachment.respond_to?(:checksum) ? attachment.checksum : nil,
      }.compact
    end

    # PublicationJsonLdService returns a single flat node object (no '@graph'),
    # so the no-graph branch must wrap it in an Array literal: Array(hash)
    # would splat it into [key, value] pairs and break every downstream reader.
    def embedded_schema_org_graph
      return @embedded_schema_org_graph if defined?(@embedded_schema_org_graph)

      payload = publication_json_ld
      @embedded_schema_org_graph =
        if payload.blank?
          []
        else
          graph = payload['@graph'] || payload[:@graph]
          Array(graph || [payload]).map { |entity| without_scoped_context(entity) }
        end
    end

    # An embedded node object carries its own '@context' (schema.org), which
    # inside an RO-Crate @graph would act as a node-scoped context and remap
    # the crate's terms. The crate declares a single context at the root.
    def without_scoped_context(entity)
      return entity unless entity.is_a?(Hash)

      entity.except('@context', :@context)
    end

    def publication_json_ld
      JsonLd::PublicationJsonLdService.new(publication).generate
    rescue StandardError => e
      Rails.logger.error ['RO-Crate embed error:', e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      nil
    end

    def schema_org_refs
      embedded_schema_org_graph.filter_map { |entity| ref(entity) }
    end

    def ref(entity)
      id = entity['@id'] || entity[:@id]
      id ? { '@id': id } : nil
    end

    # Flattened-graph helpers: hoist contextual entities (Person/Organization/
    # License) into @entities keyed by @id and return { '@id': ... } references.

    def creator_refs(taggable)
      authors_from_taggable_data(taggable).map { |person| register_person(person) }
    end

    def register_person(person)
      id = person_id(person)
      entity = { '@id': id }.merge(person)
      entity[:affiliation] = register_organization(person[:affiliation]) if person[:affiliation]
      register(id, entity)
      { '@id': id }
    end

    def register_organization(org)
      id = org[:url] || org[:@id] || "#organization-#{slug(org[:name])}"
      register(id, { '@id': id }.merge(org))
      { '@id': id }
    end

    def license_ref
      url = license_url
      return nil if url.blank?

      register(url, { '@id': url, '@type': 'CreativeWork', name: license_name(url) }.compact)
      { '@id': url }
    end

    # First-occurrence wins; later registrations only fill in previously-absent keys.
    def register(id, entity)
      @entities[id] = (@entities[id] || {}).merge(entity.compact) { |_key, old, _new| old }
      id
    end

    def person_id(person)
      orcid = person[:identifier]
      return orcid_uri(orcid) if orcid.present?

      name = person[:name].presence || [person[:givenName], person[:familyName]].compact.join(' ')
      "#person-#{slug(name)}"
    end

    def orcid_uri(orcid)
      return orcid if orcid.start_with?('http')

      "https://orcid.org/#{orcid}"
    end

    def slug(str)
      str.to_s.downcase.gsub(/[^a-z0-9]+/, '-').gsub(/\A-|-\z/, '')
    end

    def license_name(url)
      rights_name = rights_data[:rightsName].presence if rights_data.is_a?(Hash)
      rights_name || LICENSE_NAMES[url] || url
    end

    def file_refs(attachments)
      packaged_attachments(attachments).map { |info| { '@id': zip_path_for(info) } }
    end

    # Assigned by the same call the archive uses for its entry paths, so the
    # crate's @id values and those paths cannot drift apart.
    def zip_path_for(info)
      @paths.fetch(info)
    end

    def root_name
      "Chemotion Publication #{publication.id} (#{publication.element_type})"
    end

    def root_description
      taggable = publication.respond_to?(:taggable_data) ? publication.taggable_data : nil
      taggable&.dig('description').presence || 'Chemotion publication packaged as RO-Crate.'
    end

    def published_date
      value = publication.respond_to?(:published_at) ? publication.published_at : nil
      value ||= publication.respond_to?(:updated_at) ? publication.updated_at : nil
      iso_timestamp(value)
    end

    # taggable_data['license'] holds a short label ('CC BY-SA', 'CC0',
    # 'No License'), not a URL. Publication#rights_data already resolves those
    # to an SPDX rightsURI, and yields an empty one for 'No License' — in which
    # case the crate omits the license rather than inventing a relative @id.
    def rights_data
      return @rights_data if defined?(@rights_data)

      @rights_data = publication.respond_to?(:rights_data) ? publication.rights_data : nil
    end

    def license_url
      return rights_data[:rightsURI].presence if rights_data.is_a?(Hash)

      nil
    end

    def identifier_url
      doi = publication.respond_to?(:public_doi) ? publication.public_doi : nil
      full = doi.respond_to?(:full_doi) ? doi.full_doi : nil
      full ? doi_url(full) : nil
    end
  end
end
