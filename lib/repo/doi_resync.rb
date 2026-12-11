# frozen_string_literal: true

module Repo
  # Repairs publication trees whose DOI reservations no longer describe their
  # element.
  #
  # Publishing#check_doi used to release a stale reservation without reserving a
  # replacement, so a structure edit during review left publications.doi_id
  # pointing at a row whose `doiable` had been cleared. `element.doi` resolves
  # through `has_one :doi, as: :doiable`, so those elements render with no DOI at
  # all -- on the review page, in SampleEntity, and in the DataCite metadata.
  #
  # The callback no longer does that, but trees broken before the fix have to be
  # repaired in place. Reservations that were never registered at DataCite are
  # safe to replace; minted ones are not, and are refused.
  class DoiResync
    Change = Struct.new(:element_type, :element_id, :publication_id, :was, :now, keyword_init: true)

    attr_reader :changes

    def initialize(publication_id:, dry_run: true, out: $stdout)
      @publication = Publication.find(publication_id)
      @root = @publication.root
      @dry_run = dry_run
      @out = out
      @changes = []
    end

    def run
      guard!

      ActiveRecord::Base.transaction do
        resync(@root.element) if @root.element_type != 'Sample'
        sample_publications.each { |pub| resync(pub.element) }
        clear_cached_metadata

        raise ActiveRecord::Rollback if @dry_run
      end

      report
      @changes
    end

    private

    def tree
      @tree ||= ([@root] + @root.descendants).sort_by(&:id)
    end

    def sample_publications
      tree.select { |pub| pub.element_type == 'Sample' }
    end

    def guard!
      raise "publication #{@root.id} is #{@root.state}" if @root.state == Publication::STATE_COMPLETED

      minted = tree.filter_map { |pub| pub.doi if pub.element&.doi_registered?(pub.doi) }
      return if minted.empty?

      raise "DOIs already registered at DataCite: #{minted.map(&:full_doi).join(', ')}"
    end

    # #reserve_suffix keeps a matching reservation and mints a fresh one
    # otherwise; everything downstream of it has to be repointed by hand,
    # because the publication rows were written at submission time and are not
    # maintained afterwards.
    def resync(element)
      return if element.nil?

      was = element.doi&.full_doi
      element.reserve_suffix
      element.association(:doi).reload
      repoint(element, was)

      return unless element.respond_to?(:analyses)

      element.resync_analyses_dois
      element.analyses.each { |analysis| repoint(analysis, analysis.doi&.full_doi) }
      element.tag_reserved_suffix(element.analyses)
    end

    def repoint(element, was)
      pub = Publication.find_by(element: element)
      return if pub.nil? || element.doi.nil?
      return if pub.doi_id == element.doi.id && was == element.doi.full_doi

      @changes << Change.new(
        element_type: element.class.name, element_id: element.id,
        publication_id: pub.id, was: was, now: element.doi.full_doi
      )
      pub.update!(doi: element.doi)
      tag_publication_doi(element)
    end

    # tag.taggable_data['publication']['doi'] is what the repository pages link to
    def tag_publication_doi(element)
      return if element.is_a?(Container)

      tag = element.tag
      data = tag.taggable_data || {}
      return unless data['publication'].is_a?(Hash)

      data['publication']['doi'] = element.doi.full_doi
      tag.update!(taggable_data: data)
    end

    # regenerated from the live DOI by
    # Publication#transition_from_start_to_metadata_uploading!
    def clear_cached_metadata
      # rubocop:disable Rails/SkipsModelValidations -- a cache column, not data
      tree.each do |pub|
        next if pub.metadata_xml.blank? && pub.oai_metadata_xml.blank?

        pub.update_columns(metadata_xml: nil, oai_metadata_xml: nil)
      end
      # rubocop:enable Rails/SkipsModelValidations
    end

    def report
      mode = @dry_run ? ' [dry run]' : ''
      @out.puts "publication #{@root.id} (#{@root.element_type}/#{@root.element_id})#{mode}"
      if @changes.empty?
        @out.puts '  nothing to repair'
        return
      end
      @changes.each do |c|
        @out.puts "  #{c.element_type}/#{c.element_id} pub #{c.publication_id}: #{c.was || 'none'} -> #{c.now}"
      end
    end
  end
end
