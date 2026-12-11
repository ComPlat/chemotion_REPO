# frozen_string_literal: true

# Releases, one after the other, the embargo bundles whose submitters asked for a release
# (Repo::EmbargoReleaseRequest). A release publishes every submission of a bundle at
# once, and the publication search computes rows published in the last 6 hours live
# (v_publication_search_delta_v04.sql), so a large release slows the publication pages down for
# hours. Run at night, that happens outside working hours.
# Registered in config/initializers/delayed_job_config.rb; schedule via CRON_CONFIG_EMBARGO_RELEASE,
# else .default_cron.
class EmbargoReleaseJob < ApplicationJob
  queue_as :embargo_release

  CRON_VARIABLE = 'CRON_CONFIG_EMBARGO_RELEASE'

  # Daily at 23:00 Berlin time. The 6-hour search window starts when a publication completes in
  # ChemotionEmbargoPubchemJob (DOIs, PubChem), not at 23:00. That took 50 minutes for the
  # largest bundle so far (1,666 publications, 2026-10), so a bundle is out of the window by about
  # 06:00. Bundles of one night publish one after the other, so their times add up.
  def self.default_cron
    '0 23 * * * Europe/Berlin'
  end

  # When the next run is due: the run_at of the scheduled cron row, else the time the configured
  # schedule gives (the row is created on boot). nil when the job is disabled.
  # A run_at that has passed means the run is on, and has read its list already, or the worker is
  # behind; either way the next time of the schedule is the one a request made now can count on.
  def self.next_run_at
    row = Delayed::Job.where('handler LIKE ?', "%#{name}%").where.not(cron: nil)
                      .where(failed_at: nil).order(:run_at).first
    return row.run_at if row && row.run_at > Time.current

    next_time(row&.cron || ENV.fetch(CRON_VARIABLE, nil).presence || default_cron)
  rescue StandardError
    nil
  end

  def self.next_time(cron)
    cron == 'disabled' ? nil : Fugit.parse_cronish(cron)&.next_time&.to_t
  end

  def self.requested
    Publication.where(element_type: 'Collection', state: Publication::STATE_PENDING)
               .where('taggable_data ->> ? IS NOT NULL', Repo::EmbargoReleaseRequest::KEY)
               .order(:id)
  end

  def perform
    self.class.requested.each { |col_pub| release(col_pub) }
  end

  private

  # The request is cleared before the release runs, never after: a release that fails half-way
  # has to be looked at by hand, not repeated the next night. A request cancelled since the list
  # was read is gone by then, and the bundle is skipped. One bundle failing does not hold up the
  # others.
  def release(col_pub)
    request = col_pub.taggable_data[Repo::EmbargoReleaseRequest::KEY]
    return if Repo::EmbargoReleaseRequest.clear(col_pub).zero?

    result = Repo::EmbargoHandler.release_embargo(col_pub.element_id, request['requested_by'])
    log(col_pub, request, result)
    notify_failure(col_pub, request, result) if result[:error]
  rescue StandardError => e
    log(col_pub, request, error: e.message)
  end

  def log(col_pub, request, result)
    Repo::EmbargoHandler.logger.info(
      "[#{self.class.name}] embargo_collection_id: #{col_pub.element_id}, " \
      "requested_by: #{request&.dig('requested_by')}, result: #{result.inspect}",
    )
  end

  # A refused release can be requested again once the bundle is fixed. One that stopped half-way
  # may have marked the bundle released already; release_embargo has told the administrators.
  def notify_failure(col_pub, request, result)
    label = col_pub.taggable_data&.dig('label')
    subject = if result[:aborted]
                "The scheduled release of Embargo Collection #{label} stopped with an error: #{result[:error]} " \
                  'An administrator has been notified and will complete it.'
              else
                "The scheduled release of Embargo Collection #{label} did not run: #{result[:error]} " \
                  'Please request the release again.'
              end
    Message.create_msg_notification(channel_subject: Channel::PUBLICATION_REVIEW,
                                    message_from: request['requested_by'], data_args: { subject: subject })
  rescue StandardError => e
    Rails.logger.warn("#{self.class.name} failure notification failed: #{e.message}")
  end
end
