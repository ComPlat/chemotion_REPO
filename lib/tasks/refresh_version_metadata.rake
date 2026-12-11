# frozen_string_literal: true

# Brings the DataCite records of published samples, reactions and analyses up to date with their
# concept: each version's record then says it is part of the concept DOI (IsPartOf), and a version
# that has been succeeded says so (IsPreviousVersionOf).
#
# Everything published before versioning got its concept afterwards (publications:init_concept),
# so its stored record has neither link. The publishing pipeline keeps new publications current;
# this task is for the ones already out, and for a previous version whose refresh failed when its
# successor was published.
#
# Usage (after publications:mint_concept_dois[apply]):
#   bundle exec rake publications:refresh_version_metadata           # dry run
#   bundle exec rake 'publications:refresh_version_metadata[apply]'  # upload and store
#   IDS=123,456 / LIMIT=10 select a subset (publication ids)
#
# A record is regenerated and compared with the stored one; only one that changed is uploaded. It
# is uploaded before it is stored, so what is stored keeps matching what DataCite holds, and a
# failed upload leaves the row for the next run. Re-running finds nothing left. With DataCite on,
# a publication waits until its concept DOI is minted, so its record never points at a DOI that
# does not resolve. The run is recorded in a tab-separated file under log/.
namespace :publications do
  desc 'Refresh DataCite records of published versions with their concept (dry run unless [apply])'
  task :refresh_version_metadata, %i[mode] => :environment do |_task, args|
    abort 'REPO_VERSIONING is not true: concepts are not in use.' unless ENV['REPO_VERSIONING'] == 'true'

    VersionMetadataRefresh::Runner.new(apply: args[:mode].to_s.casecmp('apply').zero?).run
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module VersionMetadataRefresh
  class Runner
    COLUMNS = %w[publication_id element doi outcome detail].freeze

    def initialize(apply:, out: nil)
      @apply = apply
      @out_path = out
      @counts = Hash.new(0)
    end

    def run
      File.open(out_path, 'w') do |file|
        @file = file
        @file.puts(COLUMNS.join("\t"))
        say "mode: #{@apply ? 'APPLY' : 'DRY RUN'}   DataCite: #{datacite? ? 'on' : 'off'}   record: #{out_path}"
        scope.find_each { |pub| process(pub) }
      end
      say "done: #{@counts.map { |k, v| "#{k}=#{v}" }.join(' ')}"
      @counts
    end

    private

    def scope
      scope = versioned_publications.includes(:doi)
      scope = scope.where(concept_id: Concept.joins(:doi).where.not(dois: { minted_at: nil }).select(:id)) if datacite?
      ids = ENV['IDS'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
      scope = scope.where(id: ids) if ids.any?
      scope = scope.limit(ENV['LIMIT'].to_i) if ENV['LIMIT'].to_i.positive?
      scope
    end

    def versioned_publications
      Publication.where(state: Publication::STATE_COMPLETED)
                 .where.not(concept_id: nil).where.not(element_type: 'Collection')
                 .where("taggable_data->>'scheme_only' IS DISTINCT FROM 'true'")
    end

    def process(pub)
      return record(pub, :up_to_date) if pub.datacite_metadata_xml == pub.metadata_xml
      return record(pub, :would_refresh) unless @apply

      pub.refresh_registered_metadata!
      record(pub, :refreshed)
    rescue StandardError => e
      record(pub, :failed, "#{e.class}: #{e.message}".squish.truncate(300))
    end

    def datacite?
      ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production'
    end

    def record(pub, outcome, detail = '')
      @counts[outcome] += 1
      @file.puts([pub.id, "#{pub.element_type}:#{pub.element_id}", pub.doi&.suffix, outcome, detail].join("\t"))
      say "  publication #{pub.id} #{outcome}: #{detail}" if outcome == :failed
    end

    def out_path
      @out_path ||= Rails.root.join('log', "refresh_version_metadata_#{@apply ? 'apply' : 'dryrun'}_" \
                                           "#{Time.current.strftime('%Y%m%d_%H%M%S')}.tsv").to_s
    end

    def say(msg)
      puts msg
    end
  end
end
