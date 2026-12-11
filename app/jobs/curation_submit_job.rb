# frozen_string_literal: true

# Sends the record of a curation run to the data curation server, then hands
# over to CurationPollJob. While the server is busy or unreachable it tries
# again later, giving up after RETRIES. The record id rides along as an
# argument only so the job and the worker log say which record it is for.
class CurationSubmitJob < ApplicationJob
  queue_as :curation

  RETRIES = 6

  def max_attempts
    1
  end

  def perform(publication_id, run_no, attempt = 1, record_id: nil)
    publication = Publication.find_by(id: publication_id)
    run = publication && Repo::Curation.run(publication, run_no)
    return if run.nil? || run['status'] != 'pending'

    submit(publication, run)
  rescue Repo::CurationClient::Unavailable => e
    retry_later(publication, run_no, attempt, record_id, e)
  rescue StandardError => e
    Rails.logger.error("[Curation] submit #{record_id || "pub #{publication_id} run #{run_no}"}: #{e.message}")
    Repo::Curation.update_run(publication, run_no, 'status' => 'error', 'error' => e.message) if publication
  end

  private

  def submit(publication, run)
    unless Repo::Curation.enabled?
      return Repo::Curation.update_run(publication, run['run'], 'status' => 'error', 'error' => 'curation disabled')
    end

    Repo::Curation.submit(publication, run['run'])
    CurationPollJob.set(wait: CurationPollJob.delay_for(1))
                   .perform_later(publication.id, run['run'], 1, record_id: run['record_id'])
  end

  def retry_later(publication, run_no, attempt, record_id, error)
    if attempt < RETRIES
      self.class.set(wait: (2**attempt) * 15)
          .perform_later(publication.id, run_no, attempt + 1, record_id: record_id)
    else
      Repo::Curation.update_run(publication, run_no, 'status' => 'error', 'error' => error.message)
    end
  end
end
