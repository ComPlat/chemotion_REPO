# frozen_string_literal: true

# Recurring scheduler for the repo-search materialized views. Registered in
# config/initializers/delayed_job_config.rb and scheduled by InitCronJobsJob on
# the DJ cron (schedule via CRON_CONFIG_REPO_SEARCH_MV, else .default_cron).
#
# InitCronJobsJob schedules recurring jobs with a no-arg `perform`, but
# RefreshRepoSearchMvJob#perform takes a model name and cannot be cron-scheduled
# directly. This thin wrapper bridges that: it enqueues one RefreshRepoSearchMvJob
# per MV so each keeps its own retry semantics and DJ visibility (see that job's
# header) rather than one job refreshing them all.
class RefreshRepoSearchMvCronJob < ApplicationJob
  queue_as :repo_search_mv_cron

  # Every 6 hours on Berlin wall-clock time. The interval must not exceed the
  # 6-hour window of db/views/v_publication_search_delta_v04.sql, or publications
  # drop out of search between refreshes. The night the clocks go back stretches
  # the 00:00 -> 06:00 gap to 7 hours, so publications from the first hour after
  # that midnight run are missing from search for up to an hour, once a year.
  def self.default_cron
    '0 0,6,12,18 * * * Europe/Berlin'
  end

  def perform
    RefreshRepoSearchMvJob::SUPPORTED_MODELS.each do |model_name|
      RefreshRepoSearchMvJob.perform_later(model_name)
    end
  end
end
