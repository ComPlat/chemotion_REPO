# frozen_string_literal: true

module Repo
  # Sends a submitted reaction to the data curation server and keeps what comes
  # back in publication.review['curation'], for the reviewer only.
  #
  #   review['curation'] = { 'runs' => [run, ...] }   # oldest first
  #   run = { 'run' => 1, 'record_id' => 'CRR-<pub id>', 'trigger' => 'submission',
  #           'status' => 'pending|queued|running|done|failed|error|timeout',
  #           'queued_at', 'job_id', 'submitted_at', 'finished_at', 'error',
  #           'agents' => { 'nmr' => { 'verdict', 'consistent', 'abstained', 'status', 'reason', 'error',
  #                                    'notes' }, ... } }
  #
  # Each run is a new record on the server (CRR-<id>, then CRR-<id>-r2, ...; the
  # prefix is configurable), so a resubmission does not replace the results of
  # the earlier one. A finished run also writes an entry into the review
  # history (Repo::CurationHistory).
  #
  # Curation changes the blob under a row lock on a freshly read copy; other
  # writers of the review blob read-modify-write it without one.
  module Curation # rubocop:disable Metrics/ModuleLength
    KEY = 'curation'
    FINISHED = %w[done failed error timeout].freeze
    # the review page asks the server about a run at most this often
    CHECK_INTERVAL = 30.seconds

    module_function

    def enabled?
      ExternalServicesConfig.curation_enabled?
    end

    # Adds a run for the publication of a reaction and queues it. Never raises:
    # a curation problem must not get in the way of a submission.
    def start_run(publication, trigger)
      return unless enabled? && applies_to?(publication)

      run_no = nil
      rid = nil
      update(publication) do |curation|
        runs = curation['runs'] ||= []
        run_no = runs.size + 1
        rid = record_id(publication, run_no)
        runs << { 'run' => run_no, 'record_id' => rid, 'trigger' => trigger, 'status' => 'pending',
                  'queued_at' => Time.current.iso8601 }
        # in the transaction of the run: no pending run without its job
        CurationSubmitJob.perform_later(publication.id, run_no, 1, record_id: rid)
      end
      run_no
    rescue StandardError => e
      Rails.logger.error("[Curation] start_run pub #{publication&.id}: #{e.class} #{e.message}")
      nil
    end

    # A scheme-only reaction has no analyses or description to check.
    def applies_to?(publication)
      publication&.element_type == 'Reaction' && !publication.scheme_only
    end

    # The latest run is still open and young enough to finish: another run
    # now would only check the same record again.
    def busy?(publication)
      latest = runs(publication).last
      return false if latest.nil? || FINISHED.include?(latest['status'])

      started = Time.zone.parse((latest['submitted_at'] || latest['queued_at']).to_s)
      started.present? && Time.current - started < ExternalServicesConfig.curation_poll_timeout
    end

    def record_id(publication, run_no)
      base = "#{ExternalServicesConfig.curation_record_prefix}-#{publication.id}"
      run_no == 1 ? base : "#{base}-r#{run_no}"
    end

    def runs(publication)
      publication.review&.dig(KEY, 'runs') || []
    end

    def run(publication, run_no)
      find_run(runs(publication), run_no)
    end

    def find_run(runs, run_no)
      Array(runs).find { |r| r['run'] == run_no }
    end

    # Posts the record of a run; returns the job id.
    def submit(publication, run_no, client = CurationClient.new)
      current = run(publication, run_no)
      record = CurationRecord.new(publication, current['record_id']).to_h
      job_id = client.submit_job(record)
      update_run(publication, run_no, 'job_id' => job_id, 'status' => 'queued',
                                      'submitted_at' => Time.current.iso8601, 'error' => nil)
      job_id
    end

    # Asks the server how the job of a run is doing and stores the answer;
    # a finished run also gets its review history entry, in the same write.
    # Returns the run.
    def refresh(publication, run_no, client = CurationClient.new)
      current = run(publication, run_no)
      return current if current.nil? || current['job_id'].blank? || FINISHED.include?(current['status'])

      attrs = attributes_from_job(client.job(current['job_id']))
      return current if attrs['status'] == current['status'] # still queued or running: nothing to write

      node = finish(attrs, client, publication, current) if attrs['status'] == 'done'
      update_run(publication, run_no, attrs, node)
    end

    # refresh, at most every CHECK_INTERVAL per run: the review page polls while
    # a run is open, besides CurationPollJob
    def refresh_now_and_then(publication, run_no)
      Rails.cache.fetch("curation/#{publication.id}/#{run_no}", expires_in: CHECK_INTERVAL) do
        refresh(publication, run_no)
        true
      end
    end

    # The details of a finished run: every agent's raw output (CurationDetails),
    # its verdict and the history entry, built before the row lock is taken.
    # The details only serve the history entry and are not stored.
    def finish(attrs, client, publication, current)
      CurationDetails.add_raw_output(attrs['agents'], client, current['record_id'])
      agents = attrs['agents'] || {}
      agents.each_value { |agent| agent['verdict'] = CurationHistory.verdict(agent) }
      node = CurationHistory.new(publication, current.merge(attrs)).node
      agents.each_value { |agent| agent.delete('details') }
      node
    end

    def attributes_from_job(job)
      attrs = { 'status' => job['status'], 'error' => job['error'] }
      if job['summary'].is_a?(Hash)
        attrs['agents'] = (job['summary']['agents'] || {}).transform_values do |v|
          v.slice('status', 'consistent', 'abstained', 'reason', 'error')
        end
      end
      # our own clock: the server's timestamps carry no time zone
      attrs['finished_at'] = Time.current.iso8601 if FINISHED.include?(job['status'])
      attrs
    end

    # Merges attrs into the run and inserts a history entry, if given; returns the run.
    def update_run(publication, run_no, attrs, history_node = nil)
      updated = nil
      update(publication) do |curation, review|
        updated = find_run(curation['runs'], run_no)
        updated&.merge!(attrs.stringify_keys)
        CurationHistory.insert(review, history_node) if updated && history_node
      end
      updated
    end

    def update(publication)
      publication.with_lock do
        review = publication.review || {}
        yield(review[KEY] ||= {}, review)
        # no callbacks: this is the reviewer's side data, not an edit of the publication
        publication.update_columns(review: review) # rubocop:disable Rails/SkipsModelValidations
      end
    end

    # The review blob as the given user may see it: without the curation runs
    # and history entries unless the user is a reviewer.
    def strip(review, user_id)
      return review if review.blank? || User.reviewer_ids.include?(user_id)

      stripped = review.except(KEY)
      stripped['history'] = CurationHistory.without_curation(stripped['history']) if stripped.key?('history')
      stripped
    end
  end # rubocop:enable Metrics/ModuleLength
end
