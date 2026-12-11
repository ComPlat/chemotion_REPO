# frozen_string_literal: true

module DataCiteFundingReferences
  extend ActiveSupport::Concern

  # DataCite kernel-4 makes funderIdentifierType a required attribute and restricts it to this
  # set, so anything else is a 422 for the whole document -- not just the funding block.
  #
  # The values we store are not those: the repository funding form writes 'CrossRef', and the
  # RADAR dropdown in app/javascript/.../radar/funderIdentifierTypes.js writes 'CROSS_REF_FUNDER'.
  # Normalising on the way out fixes the rows that are already stored without a data migration,
  # and an unknown value degrades to 'Other' rather than taking the document down with it.
  FUNDER_IDENTIFIER_TYPES = {
    'isni' => 'ISNI',
    'grid' => 'GRID',
    'ror' => 'ROR',
    'crossref' => 'Crossref Funder ID',
    'crossref funder id' => 'Crossref Funder ID',
    'cross_ref_funder' => 'Crossref Funder ID',
  }.freeze

  def render_funding_references(funding_references)
    return '' if funding_references.blank?

    xml = []
    xml << '<fundingReferences>'
    funding_references.each do |ref|
      xml << build_funding_reference_xml(ref)
    end
    xml << '</fundingReferences>'
    xml.join("\n")
  end

  private

  def build_funding_reference_xml(ref)
    xml = []
    xml << '  <fundingReference>'
    xml << funder_name_xml(ref)
    xml << funder_identifier_xml(ref)
    xml << award_number_xml(ref)
    xml << award_title_xml(ref)
    xml << '  </fundingReference>'
    xml.compact.join("\n")
  end

  def funder_name_xml(ref)
    return if ref[:funderName].blank?

    "    <funderName>#{xml_escape(ref[:funderName])}</funderName>"
  end

  def funder_identifier_xml(ref)
    return if ref[:funderIdentifier].blank?

    "    <funderIdentifier funderIdentifierType=\"#{funder_identifier_type(ref[:funderIdentifierType])}\">" \
      "#{xml_escape(ref[:funderIdentifier])}</funderIdentifier>"
  end

  def award_number_xml(ref)
    return if ref[:awardNumber].blank?

    if ref[:awardUri].present?
      "    <awardNumber awardURI=\"#{xml_escape(ref[:awardUri])}\">#{xml_escape(ref[:awardNumber])}</awardNumber>"
    else
      "    <awardNumber>#{xml_escape(ref[:awardNumber])}</awardNumber>"
    end
  end

  def award_title_xml(ref)
    return if ref[:awardTitle].blank?

    "    <awardTitle>#{xml_escape(ref[:awardTitle])}</awardTitle>"
  end

  def funder_identifier_type(value)
    FUNDER_IDENTIFIER_TYPES.fetch(value.to_s.strip.downcase, 'Other')
  end

  # This module builds markup, so the template emits it with <%== %>. Funding
  # metadata is user-entered ("Science & Technology Facilities Council"), so it
  # has to be escaped here instead.
  def xml_escape(value)
    CGI.escapeHTML(value.to_s)
  end
end
