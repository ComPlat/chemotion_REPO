# frozen_string_literal: true

# DataCite kernel-4 elements shared by the publication metadata templates in
# app/publish. Each helper returns markup, so templates emit it with <%== %>.
module DataCiteResourceDetails
  extend ActiveSupport::Concern

  # Dates as W3CDTF (ISO 8601), which DataCite requires; a Time interpolated
  # into the template came out as '2021-08-17 16:48:22 UTC'. Unset dates are
  # left out rather than sent empty. The record is registered before the
  # publication completes and sets published_at, and is not uploaded again,
  # so Issued falls back to today, like publicationYear; as a date, it then
  # matches the record rendered once the publication has completed.
  def render_dates(pub)
    dates = { 'Submitted' => w3cdtf(pub.created_at), 'Accepted' => w3cdtf(pub.accepted_at),
              'Issued' => (pub.published_at || Time.current).utc.to_date.iso8601 }
    xml = dates.filter_map do |type, date|
      %(    <date dateType="#{type}">#{date}</date>) if date
    end
    ['<dates>', *xml, '  </dates>'].join("\n")
  end

  def w3cdtf(time)
    time&.utc&.iso8601
  end

  def render_subjects(keyword)
    ['<subjects>', "    <subject>#{ERB::Util.html_escape(keyword)}</subject>", '  </subjects>'].join("\n")
  end

  def render_rights(rights)
    return '' if rights.blank? || rights[:rightsIdentifier].blank?

    attrs = {
      'xml:lang' => 'en-US',
      'schemeURI' => rights[:schemeURI],
      'rightsIdentifierScheme' => rights[:rightsIdentifierScheme],
      'rightsIdentifier' => rights[:rightsIdentifier],
      'rightsURI' => rights[:rightsURI],
    }.map { |name, value| %(#{name}="#{ERB::Util.html_escape(value)}") }.join(' ')
    ['<rightsList>', "    <rights #{attrs}>#{ERB::Util.html_escape(rights[:rightsName])}</rights>", '  </rightsList>']
      .join("\n")
  end

  # The media types of an analysis' files.
  def render_formats(pub)
    types = pub.json_ld_distribution(pub).filter_map { |download| download['encodingFormat'] }.uniq
    return '' if types.empty?

    ['<formats>', *types.map { |type| "    <format>#{ERB::Util.html_escape(type)}</format>" }, '  </formats>']
      .join("\n")
  end
end
