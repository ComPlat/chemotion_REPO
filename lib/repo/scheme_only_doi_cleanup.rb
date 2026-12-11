# frozen_string_literal: true

module Repo
  # Removes the reserved DOI from where scheme-only publications recorded it before they
  # stopped doing so. A scheme-only reaction, and the samples and analyses under it, is never
  # registered at DataCite (Publication#datacite_enabled?), yet registration used to write its
  # reserved DOI to its taggable_data, to its element's tag, into its stored DataCite XML (the
  # OAI-PMH feed serves oai_metadata_xml) and into its stored JSON-LD file.
  #
  # The Doi row itself stays, as the element's reservation, but an unregistered one moves under
  # Doi::SCHEME_ONLY_PREFIX (Doi#move_to_scheme_only!), out of the numbering of the DOIs that get
  # registered. That frees the number only when it is the molecule's last: a scheme-only DOI
  # between two registered ones remains a gap. The publication zips are not regenerated here.
  class SchemeOnlyDoiCleanup
    DOI_KEYS = %w[doi analysis_doi].freeze

    def initialize(publication_id: nil, dry_run: true, out: $stdout)
      @publication_id = publication_id
      @dry_run = dry_run
      @out = out
    end

    # Returns the number of publications that had something to remove.
    def run
      found = 0
      scope.find_each do |pub|
        changes = findings(pub)
        next if changes.empty?

        found += 1
        @out.puts "#{pub.id}\t#{pub.element_type} #{pub.element_id}\t#{pub.state}\t#{changes.join(', ')}"
        clean(pub) unless @dry_run
      end
      @out.puts "#{found} scheme-only publication(s) #{@dry_run ? 'to clean' : 'cleaned'}"
      found
    end

    private

    def scope
      pubs = Publication.where("publications.taggable_data->>'scheme_only' = 'true'").order(:id)
      @publication_id ? pubs.where(id: @publication_id) : pubs
    end

    def findings(pub)
      [
        ('taggable_data' if (DOI_KEYS & (pub.taggable_data || {}).keys).any?),
        ('element tag' if (DOI_KEYS & element_tag_publication(pub).keys).any?),
        ('metadata_xml' if stored_xml?(pub)),
        ('JSON-LD file' if pub.json_ld_file_path.present?),
        ('DOI number' if numbered?(pub.doi)),
      ].compact
    end

    # rubocop:disable Rails/SkipsModelValidations -- a correction of stored data, not an edit
    def clean(pub)
      pub.update_columns(taggable_data: (pub.taggable_data || {}).except(*DOI_KEYS),
                         metadata_xml: nil, oai_metadata_xml: nil)
      clean_element_tag(pub)
      pub.store_json_ld! if pub.json_ld_file_path.present?
      pub.doi.move_to_scheme_only! if numbered?(pub.doi)
    end

    def clean_element_tag(pub)
      tag = element_tag(pub)
      data = element_tag_publication(pub)
      return if tag.nil? || (DOI_KEYS & data.keys).empty?

      tag.update_columns(taggable_data: tag.taggable_data.merge('publication' => data.except(*DOI_KEYS)))
    end
    # rubocop:enable Rails/SkipsModelValidations

    def stored_xml?(pub)
      pub.metadata_xml.present? || pub.oai_metadata_xml.present?
    end

    # Unregistered, and still among the DOIs that get registered.
    def numbered?(doi)
      doi.present? && !doi.scheme_only? && !doi.minted? && doi.minted_at.blank?
    end

    def element_tag(pub)
      ElementTag.find_by(taggable_type: pub.element_type, taggable_id: pub.element_id)
    end

    def element_tag_publication(pub)
      data = element_tag(pub)&.taggable_data&.dig('publication')
      data.is_a?(Hash) ? data : {}
    end
  end
end
