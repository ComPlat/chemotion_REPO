# frozen_string_literal: true

module Repo
  # Fills in `dois.doiable_type` on rows that carry a `doiable_id` but no type.
  #
  # `Doi` is polymorphic (`belongs_to :doiable, polymorphic: true`) and every
  # element reads its DOI back through `has_one :doi, as: :doiable`, which
  # matches on BOTH columns. A row with a null type is therefore invisible from
  # the element side: `publication.doi` resolves (it goes through
  # `publications.doi_id`), but `element.doi` returns nil, so the repository
  # pages, the element entities and the DataCite metadata all render without a
  # DOI.
  #
  # The type is recovered from the publication that points at the row, which is
  # authoritative: `publications.element_type` is the class the DOI was reserved
  # for. Only rows where that publication agrees with `doiable_id` are touched.
  class DoiTypeBackfill
    MISSING_TYPE_SQL = 'doiable_type IS NULL AND doiable_id IS NOT NULL'

    Finding = Struct.new(:doi_id, :suffix, :publication_id, :element_type, :element_id, :skip_reason,
                         keyword_init: true) do
      def repairable?
        skip_reason.nil?
      end
    end

    attr_reader :findings

    def initialize(doi_id: nil, dry_run: true, out: $stdout)
      @doi_id = doi_id
      @dry_run = dry_run
      @out = out
      @findings = []
    end

    def run
      ActiveRecord::Base.transaction do
        scope.find_each { |doi| backfill(doi) }

        raise ActiveRecord::Rollback if @dry_run
      end

      report
      @findings
    end

    private

    def scope
      rel = Doi.where(MISSING_TYPE_SQL).order(:id)
      @doi_id ? rel.where(id: @doi_id) : rel
    end

    def backfill(doi)
      publication = publications_for(doi).first
      finding = build_finding(doi, publication)
      @findings << finding
      return unless finding.repairable?

      # a data repair: no validation or callback may fire
      doi.update_columns(doiable_type: publication.element_type) # rubocop:disable Rails/SkipsModelValidations
    end

    def publications_for(doi)
      @publications_for ||= {}
      @publications_for[doi.id] ||= Publication.where(doi_id: doi.id).order(:id).to_a
    end

    def build_finding(doi, publication)
      Finding.new(
        doi_id: doi.id, suffix: doi.suffix, publication_id: publication&.id,
        element_type: publication&.element_type, element_id: publication&.element_id,
        skip_reason: skip_reason(doi, publication)
      )
    end

    def skip_reason(doi, publication)
      return 'no publication points at this DOI, so the type cannot be recovered' if publication.nil?
      return 'more than one publication points at this DOI' if publications_for(doi).length > 1
      return 'the publication describes a different element than doiable_id' if publication.element_id != doi.doiable_id
      return 'the element is gone' if publication.element.nil?
      return nil unless rival_doi?(doi, publication)

      'the element already has a DOI of that type'
    end

    # has_one :doi, as: :doiable would become ambiguous
    def rival_doi?(doi, publication)
      Doi.where(doiable_type: publication.element_type, doiable_id: publication.element_id)
         .where.not(id: doi.id).exists?
    end

    def report
      repairable, skipped = @findings.partition(&:repairable?)
      @out.puts "doi type backfill#{' [dry run]' if @dry_run}"
      @out.puts '  nothing to backfill' if repairable.empty?
      repairable.each { |finding| @out.puts "  #{line(finding)}" }
      report_skipped(skipped)
      @out.puts format('  %<count>d %<verb>s, %<skipped>d skipped',
                       count: repairable.length, skipped: skipped.length,
                       verb: @dry_run ? 'to backfill' : 'backfilled')
    end

    def report_skipped(skipped)
      skipped.group_by(&:skip_reason).sort_by { |_reason, group| -group.length }.each do |reason, group|
        @out.puts format('  SKIP %<count>5d  %<reason>s', count: group.length, reason: reason)
      end
    end

    def line(finding)
      format('doi %<doi>-7s publication %<pub>-7s -> %<type>s/%<element>s   %<suffix>s',
             doi: finding.doi_id, pub: finding.publication_id, type: finding.element_type,
             element: finding.element_id, suffix: finding.suffix)
    end
  end
end
