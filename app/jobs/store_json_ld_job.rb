# frozen_string_literal: true

# Builds the JSON-LD file of a publication again, queued by JsonLdFile#store_json_ld! to run RETRY_AFTER
# after OLS could not answer for one of its terms. It fails while OLS still cannot, and the failed row
# stays in delayed_jobs to be run again by hand: StoreJsonLdJob.perform_now(id), or clear the row's
# failed_at, locked_at and locked_by (a worker skips a row still locked).
class StoreJsonLdJob < ApplicationJob
  queue_as :store_json_ld

  class OlsUnavailable < StandardError; end

  # Long enough for the outage that caused the miss, and the pause it set, to be over.
  RETRY_AFTER = 30.minutes

  def max_attempts
    1
  end

  def destroy_failed_jobs?
    false
  end

  def perform(publication_id)
    publication = Publication.find_by(id: publication_id, state: Publication::STATE_COMPLETED)
    # withdrawn since, so there is no file to build
    return if publication.nil?

    # This run is the retry: ask OLS even if this worker has paused it.
    JsonLd::BaseJsonLdService.ols_down_until = nil
    stored = publication.store_json_ld!(retry_ols: false)
    raise "JSON-LD of publication #{publication_id} not stored (see log/publication.log)" unless stored
    return unless publication.json_ld_service.ols_missed

    raise OlsUnavailable, "OLS still cannot answer for the JSON-LD of publication #{publication_id}"
  end
end
