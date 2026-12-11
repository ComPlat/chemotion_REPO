# frozen_string_literal: true

# Mints the concept DOI of every completed publication that does not have one at DataCite yet.
#
# A concept DOI spans all versions of a sample, reaction or analysis. The publishing pipeline
# mints it alongside the version DOI, but only for what it publishes while REPO_VERSIONING is on.
# Everything published before that gets its concept from Repo::ConceptHandler.init_concept, which
# only creates the rows -- the DOI then shows on the public page without resolving. This task
# uploads each such concept's metadata and mints its DOI.
#
# Usage (run Repo::ConceptHandler.init_concept first):
#   bundle exec rake publications:mint_concept_dois           # dry run, prints the plan
#   bundle exec rake 'publications:mint_concept_dois[apply]'  # upload and mint
#
# Selecting a subset:
#   IDS=12,34 bundle exec rake 'publications:mint_concept_dois[apply]'   # concept ids
#   LIMIT=10  bundle exec rake 'publications:mint_concept_dois[apply]'
#
# Every concept the run involved is recorded in a tab-separated file under log/. It is
# idempotent: a concept whose DOI is marked minted, by this task or by the pipeline, is skipped,
# so re-running after a partial failure only retries what is still missing. DataCite is only
# called where the publishing pipeline would call it (DATACITE_MODE=test or
# PUBLISH_MODE=production); elsewhere [apply] stores the metadata and leaves the DOI unminted.
namespace :publications do
  desc 'Mint the concept DOIs of completed publications (dry run unless [apply])'
  task :mint_concept_dois, %i[mode] => :environment do |_task, args|
    abort 'REPO_VERSIONING is not true: concept DOIs are not in use.' unless ENV['REPO_VERSIONING'] == 'true'

    ConceptDoiMint::Runner.new(apply: args[:mode].to_s.casecmp('apply').zero?).run
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module ConceptDoiMint
  class Runner
    COLUMNS = %w[concept_id concept_doi publication_id element_type element_id outcome detail].freeze

    def initialize(apply:, out: nil)
      @apply = apply
      @out_path = out
      @uploads = ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production'
      @counts = Hash.new(0)
    end

    def run
      File.open(out_path, 'w') do |file|
        @file = file
        @file.puts(COLUMNS.join("\t"))
        say "mode: #{@apply ? 'APPLY' : 'DRY RUN'}   DataCite: #{@uploads ? 'on' : 'off'}   record: #{out_path}"
        concepts = scope.to_a
        say "concepts without a minted DOI: #{concepts.size}"
        concepts.each { |concept| process(concept) }
      end
      say "done: #{@counts.map { |k, v| "#{k}=#{v}" }.join(' ')}"
    end

    private

    # Concepts of completed, non-scheme-only publications whose DOI is not minted. Collections
    # never have a concept, and the pipeline does not register scheme-only reactions at all.
    def scope
      scope = Concept.where(id: completed_concept_ids).joins(:doi).where(dois: { minted_at: nil })
                     .includes(:doi).order(:id)
      wanted = ENV['IDS'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
      scope = scope.where(id: wanted) if wanted.any?
      scope = scope.limit(ENV['LIMIT'].to_i) if ENV['LIMIT'].to_i.positive?
      scope
    end

    def completed_concept_ids
      Publication.where(state: Publication::STATE_COMPLETED)
                 .where.not(concept_id: nil).where.not(element_type: 'Collection')
                 .where("taggable_data->>'scheme_only' IS DISTINCT FROM 'true'")
                 .select(:concept_id)
    end

    def process(concept)
      pub = latest_completed(concept)
      xml = pub.datacite_metadata_xml(for_concept: true)
      identifier = xml[%r{<identifier identifierType="DOI">https://dx\.doi\.org/([^<]+)</identifier>}, 1]
      unless identifier == concept.doi.full_doi
        return record(concept, pub, 'failed', "document identifies #{identifier.inspect}, not the concept DOI")
      end
      return record(concept, pub, 'would_mint', url(concept)) unless @apply

      mint(concept, xml)
      concept.update!(metadata_xml: xml)
      concept.update_tag
      if @uploads
        concept.doi.update!(minted: true, minted_at: Time.current)
        record(concept, pub, 'minted', url(concept))
      else
        record(concept, pub, 'stored', 'DataCite off: metadata stored, DOI not minted')
      end
    rescue StandardError => e
      record(concept, pub, 'failed', "#{e.class}: #{e.message}".squish.truncate(500))
    end

    # The concept document is built from its newest version, as the pipeline does.
    def latest_completed(concept)
      concept.publications_newest_first.where(state: Publication::STATE_COMPLETED).first
    end

    # Metadata first: DataCite refuses to mint a DOI it has no metadata for.
    def mint(concept, xml)
      return unless @uploads

      check(mds.upload_metadata(xml), 'metadata upload')
      check(mds.mint(concept.doi.full_doi, url(concept)), 'mint')
    end

    def url(concept)
      "https://#{mds.doi_domain}/inchikey/#{concept.doi.suffix}"
    end

    def mds
      @mds ||= Repo::Datacite::Mds.new
    end

    # The body carries DataCite's reason; `Net::HTTPResponse#inspect` shows only the status line.
    def check(resp, step)
      return if resp.is_a?(Net::HTTPSuccess)

      raise "DataCite #{step} failed: #{resp.inspect} body: #{resp.body.to_s.strip.truncate(300)}"
    end

    def record(concept, pub, outcome, detail)
      @counts[outcome] += 1
      @file.puts([concept.id, concept.doi&.full_doi, pub&.id, pub&.element_type, pub&.element_id,
                  outcome, detail].join("\t"))
      say "  concept #{concept.id} #{outcome}: #{detail}" unless outcome == 'would_mint'
    end

    def out_path
      @out_path ||= Rails.root.join('log', "mint_concept_dois_#{@apply ? 'apply' : 'dryrun'}_" \
                                           "#{Time.current.strftime('%Y%m%d_%H%M%S')}.tsv").to_s
    end

    def say(msg)
      puts msg
    end
  end
end
