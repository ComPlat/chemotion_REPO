# frozen_string_literal: true

module Repo
  # A submitter's request to release an embargo bundle, kept until EmbargoReleaseJob runs it.
  #
  # Releasing publishes every submission of the bundle at once, and for the 6 hours after
  # (v_publication_search_delta) the publication search computes those rows live instead of
  # reading them from its snapshot, which slows the publication pages down. So the Release button
  # only records a request; the job releases the bundle at night (Repo::EmbargoHandler.release_embargo).
  class EmbargoReleaseRequest
    # Where the request waits, in the bundle publication's taggable_data.
    KEY = 'release_request'

    def self.request(embargo_collection_id, user_id)
      embargo_collection = Collection.find(embargo_collection_id)
      current_user = User.find(user_id)
      col_pub = embargo_collection.publication
      error = Repo::EmbargoHandler.release_error(embargo_collection, col_pub, current_user)
      return { error: error } if error

      request = col_pub.taggable_data&.dig(KEY)
      already = request.present?
      request = record(col_pub, current_user) unless already
      { message: message(embargo_collection, request, already: already), release_request: request }
    rescue StandardError => e
      context = "[request_release] embargo_collection_id: #{embargo_collection_id}, user_id: #{user_id}"
      Repo::EmbargoHandler.logger.error [context, e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      { error: e.message }
    end

    # One UPDATE that adds the key, rather than writing back the copy loaded with col_pub, which
    # would undo metadata a refresh stored in between. Skipping callbacks, it leaves the DataCite
    # XML alone: a request changes no metadata.
    # rubocop:disable Rails/SkipsModelValidations
    def self.record(col_pub, current_user)
      request = { 'requested_by' => current_user.id, 'requested_at' => Time.now.utc.iso8601,
                  'scheduled_for' => EmbargoReleaseJob.next_run_at&.utc&.iso8601 }
      Publication.where(id: col_pub.id).update_all(
        ["taggable_data = COALESCE(taggable_data, '{}'::jsonb) || jsonb_build_object(?, ?::jsonb)",
         KEY, request.to_json],
      )
      Repo::EmbargoHandler.logger.info("[request_release] embargo_collection_id: #{col_pub.element_id}, " \
                                       "user_id: #{current_user.id}, scheduled_for: #{request['scheduled_for']}")
      request
    end

    # Removes the request in one UPDATE and answers how many it removed (0 or 1), so the nightly
    # run and a cancel never both take the same request. Leaves col_pub as it was loaded.
    def self.clear(col_pub)
      Publication.where(id: col_pub.id)
                 .where('taggable_data ->> ? IS NOT NULL', KEY)
                 .update_all(['taggable_data = taggable_data - ?', KEY])
    end
    # rubocop:enable Rails/SkipsModelValidations

    # Takes the request back before EmbargoReleaseJob runs it. The endpoint lets the reviewers and
    # the bundle's submitters do it; the bundle itself stays as it is.
    def self.cancel(embargo_collection_id, user_id)
      embargo_collection = Collection.find(embargo_collection_id)
      col_pub = embargo_collection.publication
      label = embargo_collection.label
      unless col_pub&.state == Publication::STATE_PENDING
        return { error: "Embargo #{label} has already been released." }
      end
      return { error: "Embargo #{label} has no scheduled release." } if clear(col_pub).zero?

      Repo::EmbargoHandler.logger.info("[cancel_release] embargo_collection_id: #{embargo_collection.id}, " \
                                       "user_id: #{user_id}")
      { message: "The scheduled release of Embargo #{label} has been cancelled." }
    rescue StandardError => e
      context = "[cancel_release] embargo_collection_id: #{embargo_collection_id}, user_id: #{user_id}"
      Repo::EmbargoHandler.logger.error [context, e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      { error: e.message }
    end

    def self.message(embargo_collection, request, already: false)
      at = request['scheduled_for'].presence && Time.zone.parse(request['scheduled_for'])
      at &&= at.in_time_zone('Europe/Berlin').strftime('%Y-%m-%d %H:%M %Z')
      when_text = at ? "at #{at}" : 'with the next nightly release'
      return "Embargo #{embargo_collection.label} is already scheduled for release #{when_text}." if already

      "Embargo #{embargo_collection.label} is scheduled for release #{when_text}. " \
        'Releases run at night and can be cancelled until then; ' \
        'you will get a notification once the bundle has been published.'
    end
  end
end
