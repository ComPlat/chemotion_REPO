# frozen_string_literal: true

# Copies the Compound Platform's open data (the postgres_fdw foreign table
# `compound_open_data`) into compound_open_data_caches, which every request
# path reads instead (CompoundOpenData, com_xvial()). The publication search
# snapshot takes the provider / group of Molecule Archive samples from this
# copy at its next refresh (RefreshRepoSearchMvJob), so run this job first.
# Registered in config/initializers/delayed_job_config.rb; schedule via
# CRON_CONFIG_COMPOUND_OPEN_DATA, else .default_cron.
#
# The copy is replaced in one transaction: readers keep seeing the previous
# copy until it commits, and a remote failure rolls back to it, so an outage
# costs freshness rather than data.
class RefreshCompoundOpenDataJob < ApplicationJob
  queue_as :refresh_compound_open_data

  REMOTE_TABLE = 'compound_open_data'
  CACHE_TABLE = 'compound_open_data_caches'
  COLUMNS = %w[
    x_id x_sample_id x_data x_created_at x_updated_at x_inchikey x_sum_formular
    x_cano_smiles x_external_label x_short_label x_name x_stereo
  ].freeze
  # An unreachable remote can hang a postgres_fdw read instead of refusing it.
  STATEMENT_TIMEOUT = '5min'

  # Daily at 22:00 Berlin time, ahead of the 00:00 publication search MV refresh
  # (RefreshRepoSearchMvCronJob.default_cron) that carries the data into search.
  def self.default_cron
    '0 22 * * * Europe/Berlin'
  end

  def perform
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return log_refresh(started: started, status: 'skipped') unless remote_table?

    rows = replace_cache
    log_refresh(started: started, status: 'ok', rows: rows)
  rescue StandardError => e
    log_refresh(started: started, status: 'error', error: e)
    raise
  end

  private

  def connection
    ActiveRecord::Base.connection
  end

  # The foreign table only exists where the FDW has been set up.
  def remote_table?
    connection.select_value("SELECT to_regclass('#{REMOTE_TABLE}') IS NOT NULL")
  end

  # DELETE rather than TRUNCATE: TRUNCATE would lock readers out until commit.
  # requires_new, so a failed copy rolls back only itself when the job runs
  # inside another transaction (console, specs).
  def replace_cache
    columns = COLUMNS.join(', ')
    ActiveRecord::Base.transaction(requires_new: true) do
      connection.execute("SET LOCAL statement_timeout = '#{STATEMENT_TIMEOUT}'")
      connection.execute("DELETE FROM #{CACHE_TABLE}")
      connection.execute(<<~SQL.squish).cmd_tuples
        INSERT INTO #{CACHE_TABLE} (#{columns}, synced_at)
        SELECT #{columns}, NOW() FROM #{REMOTE_TABLE}
      SQL
    end
  end

  # One line per run in log/repo_search.log, next to the searches this data
  # feeds (filter with `grep 'source=compound_open_data'`).
  def log_refresh(started:, status:, rows: nil, error: nil)
    payload = {
      source: 'compound_open_data',
      event: 'refresh',
      status: status,
      rows: rows,
      duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1),
    }
    payload[:error] = error.message.lines.first&.strip if error
    RepoSearchConfig.logger.info(RepoSearchConfig.format_payload(payload))
  rescue StandardError => e
    Rails.logger.warn("#{self.class} logging failed: #{e.message}")
  end
end
