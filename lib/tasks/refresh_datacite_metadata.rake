# frozen_string_literal: true

# Regenerates the DataCite records of published DOIs and uploads the ones that changed, so a
# change to the metadata templates reaches DOIs that were minted before it. Unlike
# publications:reupload_datacite_metadata (malformed XML) and publications:refresh_version_metadata
# (concept links), it picks the publications by DOI or by publication date.
#
# Usage:
#   DOIS=10.14272/ABC-N.1,reaction/XYZ.1 bundle exec rake publications:refresh_datacite_metadata
#   PUBLISHED=2021      bundle exec rake 'publications:refresh_datacite_metadata[apply]'
#   PUBLISHED=2021-08   bundle exec rake 'publications:refresh_datacite_metadata[apply]'
#
# DOIS takes full DOIs, https://doi.org/ links or bare suffixes, in any case. A concept DOI picks
# all of its versions. PUBLISHED is a year or a year-month of published_at. Given both, a
# publication must match both. LIMIT=10 caps the run. One of DOIS or PUBLISHED is required, so a
# bare run cannot re-upload the whole repository.
#
# Without [apply] it is a dry run that says what would change. A record is uploaded before it is
# stored, so what is stored keeps matching what DataCite holds, and a failed upload leaves the row
# for the next run; re-running finds nothing left. The concept record of a versioned DOI follows
# its latest version. Every publication is recorded in a tab-separated file under log/.
namespace :publications do
  desc 'Re-upload DataCite metadata of published DOIs, by DOIS or PUBLISHED (dry run unless [apply])'
  task :refresh_datacite_metadata, %i[mode] => :environment do |_task, args|
    selection = DataciteMetadataRefresh::Selection.new(
      dois: ENV.fetch('DOIS', nil), published: ENV.fetch('PUBLISHED', nil),
    )
    abort selection.error if selection.error

    DataciteMetadataRefresh::Runner.new(selection, apply: args[:mode].to_s.casecmp('apply').zero?).run
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module DataciteMetadataRefresh
  # Turns DOIS and PUBLISHED into a publication scope, keeping the DOIs that matched nothing.
  class Selection
    PUBLISHED_FORMAT = /\A(\d{4})(?:-(\d{1,2}))?\z/.freeze

    attr_reader :error, :unmatched_dois

    def initialize(dois:, published:)
      @suffixes = dois.to_s.split(',').map { |doi| suffix(doi) }.reject(&:empty?).uniq
      @published = published.to_s.strip
      @unmatched_dois = []
      @error = validate
    end

    def scope
      scope = Publication.where(state: Publication::STATE_COMPLETED)
                         .where("taggable_data->>'scheme_only' IS DISTINCT FROM 'true'")
                         .includes(:doi).order(:id)
      scope = scope.where(id: publication_ids_for_dois) if @suffixes.any?
      scope = scope.where(published_at: published_range) if @published.present?
      scope
    end

    private

    def validate
      return 'Give DOIS=<doi,...> and/or PUBLISHED=<YYYY or YYYY-MM>.' if @suffixes.empty? && @published.empty?
      return "PUBLISHED must be YYYY or YYYY-MM, not #{@published.inspect}." if @published.present? && !published_range

      nil
    end

    # '10.14272/X', 'https://doi.org/10.14272/X', 'doi:10.14272/X' and 'X' all name suffix X.
    # DOIs are case-insensitive, so the suffix is compared in lower case.
    def suffix(doi)
      doi.strip.sub(%r{\A(https?://(dx\.)?doi\.org/|doi:)}i, '').sub(%r{\A10\.\d+/}, '').downcase
    end

    def published_range
      match = PUBLISHED_FORMAT.match(@published)
      return unless match

      month = match[2]&.to_i
      return if month && !(1..12).cover?(month)

      start = Time.zone.local(match[1].to_i, month || 1)
      month ? start.all_month : start.all_year
    end

    def publication_ids_for_dois
      dois = Doi.where('lower(suffix) IN (?)', @suffixes).to_a
      @unmatched_dois = @suffixes - dois.map { |doi| doi.suffix.downcase }
      concept_ids = Concept.where(doi_id: dois.map(&:id)).select(:id)
      Publication.where(doi_id: dois.map(&:id)).or(Publication.where(concept_id: concept_ids)).select(:id)
    end
  end

  class Runner
    COLUMNS = %w[publication_id element doi published_at outcome detail].freeze

    def initialize(selection, apply:, out: nil)
      @selection = selection
      @apply = apply
      @out_path = out
      @counts = Hash.new(0)
    end

    def run
      File.open(out_path, 'w') do |file|
        @file = file
        @file.puts(COLUMNS.join("\t"))
        say "mode: #{@apply ? 'APPLY' : 'DRY RUN'}   DataCite: #{datacite? ? 'on' : 'off'}   record: #{out_path}"
        scope.each { |pub| process(pub) }
        @selection.unmatched_dois.each { |doi| record_unmatched(doi) }
      end
      say "done: #{@counts.map { |k, v| "#{k}=#{v}" }.join(' ')}"
      @counts
    end

    private

    def scope
      scope = @selection.scope
      ENV['LIMIT'].to_i.positive? ? scope.limit(ENV['LIMIT'].to_i) : scope
    end

    def process(pub)
      changed = pub.datacite_metadata_xml != pub.metadata_xml
      if !@apply
        record(pub, changed ? :would_refresh : :up_to_date)
      elsif changed
        pub.refresh_registered_metadata!
        record(pub, :refreshed)
      else
        record(pub, :up_to_date)
      end
      refresh_concept(pub)
    rescue StandardError => e
      record(pub, :failed, "#{e.class}: #{e.message}".squish.truncate(300))
    end

    # The concept DOI describes the latest version.
    def refresh_concept(pub)
      concept = registered_concept_of_latest(pub)
      return unless concept

      xml = pub.datacite_metadata_xml(for_concept: true)
      return if xml == concept.metadata_xml
      return record(pub, :concept_would_refresh, concept.doi.suffix) unless @apply

      upload(xml) if pub.datacite_enabled?
      concept.update!(metadata_xml: xml)
      record(pub, :concept_refreshed, concept.doi.suffix)
    end

    # A concept DOI not minted yet is left to publications:mint_concept_dois, which registers it
    # with a freshly rendered record.
    def registered_concept_of_latest(pub)
      return unless pub.concept_versioned?

      concept = pub.concept
      concept if concept.latest_publication&.id == pub.id && concept.doi&.minted_at.present?
    end

    def upload(xml)
      resp = Repo::Datacite::Mds.new.upload_metadata(xml)
      return if resp.is_a?(Net::HTTPSuccess)

      raise "DataCite rejected the concept record: #{resp.inspect} #{resp.body.to_s.strip.truncate(300)}"
    end

    def datacite?
      ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production'
    end

    def record(pub, outcome, detail = '')
      @counts[outcome] += 1
      @file.puts([pub.id, "#{pub.element_type}:#{pub.element_id}", pub.doi&.suffix,
                  pub.published_at&.to_date, outcome, detail].join("\t"))
      say "  publication #{pub.id} #{outcome}: #{detail}" if %i[failed refreshed concept_refreshed].include?(outcome)
    end

    def record_unmatched(doi)
      @counts[:doi_not_found] += 1
      @file.puts(['', '', doi, '', :doi_not_found, 'no DOI with this suffix'].join("\t"))
      say "  DOI not found: #{doi}"
    end

    def out_path
      @out_path ||= Rails.root.join('log', "refresh_datacite_metadata_#{@apply ? 'apply' : 'dryrun'}_" \
                                           "#{Time.current.strftime('%Y%m%d_%H%M%S')}.tsv").to_s
    end

    def say(msg)
      puts msg
    end
  end
end
