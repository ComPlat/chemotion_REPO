# frozen_string_literal: true

# Repairs publications whose stored DataCite metadata is not well-formed XML.
#
# The DataCite templates used to render through plain `ERB.new`, which escapes nothing, so a raw
# `&` or `<` in user text -- an affiliation ("Bioinformatics & Scientific Data"), a literature
# URL ("?hl=&id="), an NMR description ("Impurities: <1% THF") -- broke the whole document.
# DataCite answers `422 Unprocessable Entity` to such an upload, which is what made
# ChemotionEmbargoPubchemJob fail in `transition_from_metadata_uploading_to_uploaded!`.
#
# The templates now escape, so anything published from here on is fine. This task is for the
# documents that were already stored: it regenerates each one and re-uploads it, so that DataCite
# and the OAI-PMH feed stop serving a document that no parser accepts.
#
# Usage:
#   bundle exec rake publications:reupload_datacite_metadata           # dry run, prints the plan
#   bundle exec rake 'publications:reupload_datacite_metadata[apply]'  # regenerate and upload
#   bundle exec rake 'publications:reupload_datacite_metadata[apply,/path/to/record.tsv]'
#
# Selecting a subset:
#   IDS=123,456 bundle exec rake 'publications:reupload_datacite_metadata[apply]'
#   LIMIT=10    bundle exec rake 'publications:reupload_datacite_metadata[apply]'
#
# Every publication the run involved -- repaired, skipped or failed -- is recorded in a
# tab-separated file under log/. It is idempotent: a document that already parses is skipped, so
# re-running after a partial failure only retries what is still broken.
#
# The upload happens before the write, so what is stored keeps matching what DataCite holds. A
# publication whose upload fails keeps its old row and is reported for the next run.
namespace :publications do
  desc 'Re-upload publications whose stored DataCite metadata is malformed XML (dry run unless [apply])'
  task :reupload_datacite_metadata, %i[mode out] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = DataciteMetadataRepair::Reporter.new(apply: apply, out: args[:out].presence)
    DataciteMetadataRepair::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module DataciteMetadataRepair
  module_function

  # States in which DataCite has already been given this DOI's metadata. Anything earlier (a
  # pending submission, a declined one) has nothing on the DataCite side to correct, so those are
  # regenerated locally and never uploaded -- an upload would create a draft DOI that the review
  # workflow did not ask for.
  #
  # A method rather than a constant: the rake file's body is evaluated before the :environment
  # task has loaded the app, so Publication is not defined yet at this point.
  def uploaded_states
    @uploaded_states ||= [
      Publication::STATE_DC_METADATA_UPLOADED,
      Publication::STATE_DC_DOI_REGISTERING,
      Publication::STATE_DC_DOI_REGISTERED,
      Publication::STATE_PUBCHEM_REGISTERING,
      Publication::STATE_PUBCHEM_REGISTERED,
      Publication::STATE_COMPLETING,
      Publication::STATE_COMPLETED,
      Publication::STATE_PUBLISHED,
    ].freeze
  end

  def well_formed?(xml)
    return false if xml.blank?

    Nokogiri::XML(xml, &:strict)
    true
  rescue StandardError
    false
  end

  # Both columns are written together by `persit_datacite_metadata_xml!`, but they are checked
  # separately: `oai_metadata_xml` is what the OAI-PMH feed serves, and a harvester chokes on a
  # malformed record just as DataCite does.
  def malformed?(pub)
    (pub.metadata_xml.present? && !well_formed?(pub.metadata_xml)) ||
      (pub.oai_metadata_xml.present? && !well_formed?(pub.oai_metadata_xml))
  end

  # The same guard the transitions use. Outside it the app never talks to DataCite, so neither
  # does this task -- it still regenerates and stores, which is what makes the task useful on a
  # staging copy.
  def uploads_enabled?
    ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production'
  end

  def scope
    scope = Publication.where.not(metadata_xml: [nil, '']).order(:id)
    ids = ENV['IDS'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
    ids.any? ? scope.where(id: ids) : scope
  end

  # LIMIT caps the repairs, not the scan: "try ten of them first" is what it is for, and capping
  # the scan instead would just look at the ten lowest ids, which are almost certainly fine.
  def limit
    value = ENV['LIMIT'].to_i
    value.positive? ? value : nil
  end

  def default_out_path(apply)
    name = "datacite_metadata_repair_#{apply ? 'apply' : 'dryrun'}_#{Time.current.strftime('%Y%m%d-%H%M%S')}.tsv"
    Rails.root.join('log', name)
  end

  # Walks the candidates one at a time so a single bad row cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
      @mds = Repo::Datacite::Mds.new
    end

    def run
      candidates = find_candidates
      @reporter.scanned(candidates.size)

      candidates.each do |pub|
        process(pub)
      rescue StandardError => e
        @reporter.failed(pub, e.message)
      end
    end

    private

    # Parsing every stored document is the only reliable test -- the breakage is a raw character
    # in user text, which no column predicate can spot. `find_each` keeps the whole table from
    # being loaded at once; `select` keeps it to the columns the check needs.
    def find_candidates
      candidates = []
      DataciteMetadataRepair.scope
                            .select(:id, :metadata_xml, :oai_metadata_xml)
                            .find_each(batch_size: 500) do |row|
        candidates << row.id if DataciteMetadataRepair.malformed?(row)
      end
      candidates = candidates.first(DataciteMetadataRepair.limit) if DataciteMetadataRepair.limit
      Publication.where(id: candidates).order(:id)
    end

    def process(pub)
      return @reporter.skipped(pub, 'scheme_only publication, never uploaded to DataCite') if pub.scheme_only

      xml = pub.datacite_metadata_xml
      return @reporter.still_malformed(pub) unless DataciteMetadataRepair.well_formed?(xml)

      @reporter.repairing(pub, upload_target(pub))
      return unless @apply

      upload(pub, xml)
      persist(pub)
      @reporter.repaired(pub)
    end

    def upload_target(pub)
      unless DataciteMetadataRepair.uploaded_states.include?(pub.state)
        return 'local only (state has no DataCite record yet)'
      end
      return "local only (mode #{ENV['PUBLISH_MODE'] || 'unset'})" unless DataciteMetadataRepair.uploads_enabled?

      'DataCite'
    end

    def upload(pub, xml)
      return unless DataciteMetadataRepair.uploaded_states.include?(pub.state)
      return unless DataciteMetadataRepair.uploads_enabled?

      check(@mds.upload_metadata(xml), pub.doi&.full_doi)
      return unless ENV['REPO_VERSIONING'] == 'true' && pub.concept.present?

      check(@mds.upload_metadata(pub.datacite_metadata_xml(for_concept: true)), 'concept')
    end

    # The body carries DataCite's reason; `Net::HTTPResponse#inspect` shows only the status line.
    def check(resp, label)
      return if resp.is_a?(Net::HTTPSuccess)

      raise "DataCite rejected #{label}: #{resp.inspect} body: #{resp.body.to_s.strip.truncate(500)}"
    end

    # `persit_datacite_metadata_xml!` writes both columns and the concept row, and touches no
    # other field -- the state stays exactly where it was, which matters because a completed
    # publication is the public citable record and must not move.
    def persist(pub)
      pub.persit_datacite_metadata_xml!
    end
  end

  # Prints as it goes and keeps a tab-separated record next to it, so a long apply run can be
  # followed live and audited afterwards.
  class Reporter
    COLUMNS = %w[publication_id element_type element_id state doi outcome detail].freeze

    def initialize(apply:, out: nil)
      @apply = apply
      @path = out || DataciteMetadataRepair.default_out_path(apply)
      @counts = Hash.new(0)
      @file = File.open(@path, 'w')
      @file.puts(COLUMNS.join("\t"))
      say "mode: #{apply ? 'APPLY' : 'DRY RUN'}   uploads: #{upload_mode}"
      say "record: #{@path}"
    end

    def scanned(count)
      @counts[:scanned] = count
      say "malformed publications found: #{count}"
    end

    def repairing(pub, target)
      record(pub, 'repair', target)
      say "  #{pub.id} #{pub.element_type} #{pub.state} -> #{target}"
    end

    def repaired(pub)
      @counts[:repaired] += 1
      record(pub, 'repaired', '')
    end

    def skipped(pub, reason)
      @counts[:skipped] += 1
      record(pub, 'skipped', reason)
      say "  #{pub.id} skipped: #{reason}"
    end

    # Regenerating did not help: something in the data still breaks the document, and re-uploading
    # it would only earn another 422. Left for a human.
    def still_malformed(pub)
      @counts[:still_malformed] += 1
      record(pub, 'still_malformed', 'regenerated document does not parse either')
      say "  #{pub.id} STILL MALFORMED after regeneration -- needs a look"
    end

    def failed(pub, message)
      @counts[:failed] += 1
      record(pub, 'failed', message.to_s.tr("\t\n", '  '))
      say "  #{pub.id} FAILED: #{message}"
    end

    def summary
      @file.close
      say format(
        'done -- found %<scanned>d, repaired %<repaired>d, skipped %<skipped>d, ' \
        'still malformed %<still_malformed>d, failed %<failed>d',
        scanned: @counts[:scanned], repaired: @counts[:repaired], skipped: @counts[:skipped],
        still_malformed: @counts[:still_malformed], failed: @counts[:failed]
      )
      say 'dry run -- nothing was uploaded or written' unless @apply
      say "record: #{@path}"
    end

    private

    def upload_mode
      return 'enabled' if DataciteMetadataRepair.uploads_enabled?

      "disabled (mode #{ENV['PUBLISH_MODE'] || 'unset'})"
    end

    def record(pub, outcome, detail)
      @file.puts([pub.id, pub.element_type, pub.element_id, pub.state, pub.doi&.full_doi, outcome, detail].join("\t"))
      @file.flush
    end

    def say(message)
      Rails.logger.info("[reupload_datacite_metadata] #{message}")
      puts message
    end
  end
end
