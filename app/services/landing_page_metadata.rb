# frozen_string_literal: true

# What a machine reads on a publication's landing page: the JSON-LD, citation
# meta tags, and the FAIR Signposting relations (https://signposting.org/FAIR/)
# from the page to its DOI, metadata records, licence, files and authors.
# The layout renders them into <head>; PagesController#home sends the same
# relations as a Link header.
class LandingPageMetadata
  Link = Struct.new(:href, :rel, :type, keyword_init: true)

  SCHEMA_TYPES = {
    'Sample' => 'https://schema.org/Study',
    'Reaction' => 'https://schema.org/Study',
    'Container' => 'https://schema.org/Dataset',
    'Collection' => 'https://schema.org/Collection',
  }.freeze

  MAX_HEADER_ITEMS = 20
  SAFE_HREF = /\A[^\s<>"]+\z/.freeze

  attr_reader :publication

  def initialize(publication, base_url:)
    @publication = publication
    @base_url = base_url
  end

  def doi_url
    "https://doi.org/#{publication.doi.full_doi}"
  end

  def title
    @title ||= datacite_title.presence || "#{publication.element_type} #{publication.doi.full_doi}"
  end

  # Rails escapes <, > and & in to_json, so the result is safe inside <script>.
  def json_ld_script
    json_ld.presence&.to_json
  end

  def links
    @links ||= [
      Link.new(href: doi_url, rel: 'cite-as'),
      *type_links,
      *describedby_links,
      license_link,
      *item_links,
      *author_links,
    ].compact
  end

  # RFC 8288 rendering of #links. Files are capped so the header stays within
  # proxy buffer limits; the page itself links all of them.
  def link_header
    files, others = links.partition { |link| link.rel == 'item' }
    (others + files.first(MAX_HEADER_ITEMS)).select { |link| link.href.match?(SAFE_HREF) }.map do |link|
      [%(<#{link.href}>), %(rel="#{link.rel}"), (%(type="#{link.type}") if link.type)].compact.join('; ')
    end.join(', ')
  end

  # The JSON-LD record; its endpoint builds it when none is stored.
  # Collections have none.
  def json_ld_url
    return if publication.element_type == 'Collection'

    "#{@base_url}/api/v1/public/metadata/jsonld?#{record_query}"
  end

  def meta_tags
    [
      ['citation_title', title],
      *authors.map { |author| ['citation_author', author['name']] },
      ['citation_publication_date', publication.published_at&.strftime('%Y/%m/%d')],
      ['citation_doi', publication.doi.full_doi],
      ['citation_publisher', 'Chemotion Repository'],
      ['DC.identifier', doi_url],
      ['DC.rights', license_url],
    ].reject { |tag| tag.last.blank? }
  end

  private

  # The record stored at publish time. It is never built here: that calls OLS
  # and dx.doi.org on every view. publications:store_json_ld fills in the
  # publications that have none.
  def json_ld
    publication.json_ld_record.presence
  end

  def datacite_title
    return if publication.metadata_xml.blank?

    Nokogiri::XML(publication.metadata_xml).remove_namespaces!.at_xpath('//titles/title')&.text&.strip
  end

  def type_links
    [
      Link.new(href: SCHEMA_TYPES[publication.element_type], rel: 'type'),
      Link.new(href: 'https://schema.org/AboutPage', rel: 'type'),
    ].select(&:href)
  end

  def describedby_links
    [
      Link.new(href: "#{@base_url}/api/v1/public/metadata/download?#{record_query}",
               rel: 'describedby', type: 'application/vnd.datacite.datacite+xml'),
      (Link.new(href: json_ld_url, rel: 'describedby', type: 'application/ld+json') if json_ld_url),
    ].compact
  end

  def record_query
    "type=#{publication.element_type.downcase}&id=#{publication.element_id}"
  end

  def license_url
    publication.json_ld_license
  end

  def license_link
    Link.new(href: license_url, rel: 'license') if license_url
  end

  def item_links
    publication.json_ld_files(base_url: @base_url).map do |download|
      Link.new(href: download['contentUrl'], rel: 'item',
               type: download['encodingFormat'] || 'application/octet-stream')
    end
  end

  def author_links
    authors.filter_map do |author|
      orcid = author['ORCID'].presence
      next unless orcid

      Link.new(href: orcid.start_with?('http') ? orcid : "https://orcid.org/#{orcid}", rel: 'author')
    end
  end

  def authors
    publication.taggable_data&.dig('creators') || []
  end
end
