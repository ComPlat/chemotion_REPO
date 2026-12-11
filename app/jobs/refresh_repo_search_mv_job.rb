# frozen_string_literal: true

# Refreshes a search materialized view. Enqueue once per MV so each gets
# independent retry semantics and DJ visibility.
#
#   RefreshRepoSearchMvJob.perform_later('MvPublicationSearchSnapshot')
#
# The companion regular view (`v_publication_search_delta`) covers the gap
# between refreshes via the union view.
class RefreshRepoSearchMvJob < ApplicationJob
  queue_as :repo_search_mv

  SUPPORTED_MODELS = %w[MvPublicationSearchSnapshot].freeze

  # Postgres rejects `REFRESH MATERIALIZED VIEW CONCURRENTLY` if the MV has
  # never been populated WITH DATA (typical for a freshly-created MV with
  # `no_data: true`). In that case we want to fall back to a plain refresh so
  # the view still gets populated. Anything else (lock timeout, deadlock,
  # network blip) should raise and fail the job rather than silently taking an
  # ACCESS EXCLUSIVE lock on the read path (see max_attempts below — a failure
  # is mailed to the help desk and left as a failed row, never retried).
  #
  # Postgres phrases the unpopulated-MV error differently across versions:
  # older ones say the view "has not been populated", PG16 says CONCURRENTLY
  # "cannot be used when the materialized view is not populated". Match both.
  CONCURRENT_FALLBACK_PATTERNS = [
    /has not been populated/i,
    /is not populated/i,
    /cannot be executed from a function or multi-command string/i,
    /REFRESH MATERIALIZED VIEW CONCURRENTLY cannot run inside a transaction block/i,
  ].freeze

  # Run once, never retry. A refresh that fails is almost always failing for a
  # reason a retry cannot fix (bad view definition, lock timeout under load),
  # and the delta views keep the search path correct until the next scheduled
  # run — so retrying just piles more ACCESS EXCLUSIVE pressure on the DB.
  def max_attempts
    1
  end

  # Keep the failed delayed_jobs row (failed_at + last_error) instead of
  # deleting it, so a failed refresh is visible after the fact. Overrides the
  # global Delayed::Worker.destroy_failed_jobs (true) for this job only.
  def destroy_failed_jobs?
    false
  end

  def perform(model_name)
    raise ArgumentError, "unsupported MV: #{model_name}" unless SUPPORTED_MODELS.include?(model_name)

    model = model_name.constantize
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    begin
      fell_back = refresh_with_fallback(model)
      log_mv_refresh(model: model, started: started, fell_back: fell_back)
    rescue StandardError => e
      log_mv_refresh(model: model, started: started, error: e)
      notify_help_desk(model_name, e)
      raise
    end
  end

  private

  # Mail ENV['HELPDESK'] on failure. The job does not retry, so without this a
  # failed refresh is only visible in log/repo_search.log and the failed
  # delayed_jobs row. mail_job_error is a no-op when HELPDESK is unset.
  # A mail problem must never mask the refresh error we are about to re-raise.
  def notify_help_desk(model_name, error)
    msg = "[#{model_name}] #{error.class}: #{error.message.lines.first&.strip}"
    PublicationMailer.mail_job_error(self.class.name, model_name, msg).deliver_now
  rescue StandardError => e
    Rails.logger.warn("#{self.class} help-desk notification failed: #{e.message}")
  end

  # Returns true if we used a plain (locking) refresh instead of CONCURRENTLY,
  # false if CONCURRENTLY succeeded.
  #
  # CONCURRENTLY cannot run inside a transaction block, and — critically — a
  # failed attempt aborts the surrounding transaction, which would then break
  # the plain-refresh fallback with "current transaction is aborted". So if we
  # are already inside a transaction (tests, console, an enclosing callback),
  # skip CONCURRENTLY entirely and refresh plainly (legal inside a tx).
  def refresh_with_fallback(model)
    if ActiveRecord::Base.connection.transaction_open?
      model.refresh(concurrently: false)
      return true
    end

    model.refresh(concurrently: true)
    false
  rescue ActiveRecord::StatementInvalid => e
    raise unless concurrent_fallback?(e)

    Rails.logger.error(
      "[#{self.class}] CONCURRENTLY refresh fell back for #{model.table_name}: " \
      "#{e.message.lines.first&.strip}",
    )
    model.refresh(concurrently: false)
    true
  end

  def concurrent_fallback?(error)
    msg = error.message.to_s
    CONCURRENT_FALLBACK_PATTERNS.any? { |re| msg.match?(re) }
  end

  # One structured line to log/repo_search.log per refresh, alongside the
  # search-request lines (filter with `grep 'source=mv_refresh'`). `fell_back`
  # distinguishes a CONCURRENTLY refresh from the plain locking fallback.
  # Logging never breaks the job — failures degrade to a warn.
  def log_mv_refresh(model:, started:, fell_back: nil, error: nil)
    payload = {
      source: 'mv_refresh',
      event: 'refresh',
      model: model.table_name,
      status: error ? 'error' : 'ok',
      fell_back: fell_back,
      rows: error ? nil : safe_row_count(model),
      duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1),
    }
    payload[:error] = error.message.lines.first&.strip if error
    RepoSearchConfig.logger.info(RepoSearchConfig.format_payload(payload))
  rescue StandardError => e
    Rails.logger.warn("RefreshRepoSearchMvJob logging failed: #{e.message}")
  end

  def safe_row_count(model)
    model.count
  rescue StandardError
    nil
  end
end
