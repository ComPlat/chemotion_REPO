# frozen_string_literal: true

module Import
  # Chemotion Repository additions to Import::ImportCollections, prepended at the
  # bottom of lib/import/import_collections.rb so upstream syncs of that file stay
  # conflict-free:
  #
  # 1. A zip without a JSON-object export.json fails with a reason the user can read.
  # 2. A gate transfer that imports no samples, reactions or elements fails and is
  #    rolled back; it used to report success.
  # 3. The import log records what export.json held and what was imported.
  #
  # The overrides hook into upstream steps (update_researchplan_body, import_literals).
  # spec/jobs/import_collections_job_spec.rb and
  # spec/lib/import/import_collections_summary_spec.rb fail if a sync renames them.
  module RepoImportCollections
    # Element types a gate transfer exists to deliver. A transfer that brings none of
    # them imported nothing the user can see, so it is reported as a failure.
    GATE_ELEMENT_TYPES = %w[Sample Reaction Labimotion::Element].freeze

    # A zip that cannot be imported as it is. The message is shown to the user.
    class InvalidZipError < StandardError; end
    class EmptyTransferError < InvalidZipError; end

    # Number of records per type in export.json, e.g. { 'Sample' => 3, 'Reaction' => 1 }.
    # Scalar keys such as 'source' count as 1.
    def data_summary
      return {} unless @data.is_a?(Hash)

      @data.transform_values { |records| records.is_a?(Hash) || records.is_a?(Array) ? records.size : 1 }
    end

    # Number of records per type this import created.
    def imported_summary
      @instances.transform_values(&:size)
    end

    def extract
      super
    rescue StandardError => e
      @logger.error("extract failed: #{e.class}: #{e.message}")
      raise
    end

    def import!
      super
    rescue StandardError => e
      @logger.error("import failed: #{e.class}: #{e.message}")
      raise
    end

    private

    # The first step of extract after the zip has been read, still inside its rescue,
    # so a raise here removes the attachments it created.
    def update_researchplan_body(attachments)
      @logger.info("zip: #{attachments.size} attachments, export.json: #{data_summary}")
      raise InvalidZipError, 'The zip has no export.json.' if @data.nil?
      raise InvalidZipError, "The zip's export.json is not a JSON object." unless @data.is_a?(Hash)

      super
    end

    # The last step inside import's transaction, so an empty transfer leaves nothing behind.
    def import_literals
      super
      @logger.info("imported: #{imported_summary}")
      ensure_gate_elements_imported!
    end

    def ensure_gate_elements_imported!
      return unless @gt == true
      return if GATE_ELEMENT_TYPES.any? { |type| @instances[type].present? }

      raise EmptyTransferError, 'The transfer contained no samples, reactions or elements.'
    end
  end
end
