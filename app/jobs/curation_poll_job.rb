# frozen_string_literal: true

# Polls the curation server for the job of a run until it is finished, backing
# off from 20 s to 2 min. Gives up (status 'timeout') once the run has waited
# longer than the configured poll_timeout.
class CurationPollJob < ApplicationJob
  queue_as :curation

  def self.delay_for(attempt)
    [20 * (1.5**(attempt - 1)), 120].min.round
  end

  def max_attempts
    1
  end

  def perform(publication_id, run_no, attempt = 1, record_id: nil)
    publication = Publication.find_by(id: publication_id)
    stored = publication && Repo::Curation.run(publication, run_no)
    poll(publication, stored, attempt) if stored
  rescue Repo::CurationClient::Unavailable
    run = Repo::Curation.run(publication, run_no)
    reschedule(publication, run, attempt) if run
  rescue StandardError => e
    Rails.logger.error("[Curation] poll #{record_id || "pub #{publication_id} run #{run_no}"}: #{e.class} #{e.message}")
    Repo::Curation.update_run(publication, run_no, 'status' => 'error', 'error' => e.message) if publication
  end

  private

  def poll(publication, stored, attempt)
    return if Repo::Curation::FINISHED.include?(stored['status'])

    reason = stop_reason(stored)
    return give_up(publication, stored['run'], reason) if reason

    run = Repo::Curation.refresh(publication, stored['run'])
    return if run.nil? || Repo::Curation::FINISHED.include?(run['status'])

    reschedule(publication, run, attempt)
  end

  def stop_reason(run)
    return 'curation disabled' unless Repo::Curation.enabled?

    'no job on the curation server' if run['job_id'].blank?
  end

  def give_up(publication, run_no, error)
    Repo::Curation.update_run(publication, run_no, 'status' => 'error', 'error' => error)
  end

  # a run without submitted_at cannot say how long it has waited: given up too
  def reschedule(publication, run, attempt)
    started = Time.zone.parse(run['submitted_at'].to_s)
    if started.nil? || Time.current - started > ExternalServicesConfig.curation_poll_timeout
      Repo::Curation.update_run(publication, run['run'], 'status' => 'timeout',
                                                         'error' => 'no result from the curation server in time')
    else
      self.class.set(wait: self.class.delay_for(attempt + 1))
          .perform_later(publication.id, run['run'], attempt + 1, record_id: run['record_id'])
    end
  end
end
