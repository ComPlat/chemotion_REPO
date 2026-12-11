# frozen_string_literal: true

# Submits several samples and reactions with the same authors, reviewers,
# licence and embargo bundle. They run one after the other so that a new bundle
# (embargo 0) is created once, by the first submission that succeeds, and the
# others join it; until one succeeds every attempt may create it, which keeps a
# failed submission from leaving an empty bundle behind. A failed element does
# not stop the rest: Repo::Submission has already told the submitter about it.
class BulkSubmittingJob < ApplicationJob
  include ActiveJob::Status
  queue_as :submitting

  def max_attempts
    1
  end

  def destroy_failed_jobs?
    false
  end

  def perform(params, author_ids, current_user_id)
    embargo = params[:embargo]
    params[:elements].each do |element|
      submission = Repo::Submission.new(
        type: element[:type],
        id: element[:id],
        author_ids: author_ids,
        group_leaders: params[:reviewers],
        analyses_ids: element[:analysesIds],
        refs: element[:refs],
        license: params[:license],
        embargo: embargo,
        scheme_only: false,
        scheme_params: {},
        user_id: current_user_id,
      )
      submission.submitting
      embargo = submission.embargo_collection.id if embargo&.zero? && submission.embargo_collection
    rescue StandardError => e
      log_failure(e, element, current_user_id)
    end
  end

  private

  # Writing the admin message raises without a 'CHI' admin account; that must
  # not end the loop and leave the remaining elements unsubmitted.
  def log_failure(exception, element, current_user_id)
    Publication.repo_log_exception(exception, { element: element, user: current_user_id })
  rescue StandardError => e
    Rails.logger.error("BulkSubmittingJob: #{e.message}")
  end
end
