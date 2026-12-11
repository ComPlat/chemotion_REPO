# frozen_string_literal: true

module Repo
  # What the bundle-wide edits of the embargo page share: which submissions a bundle holds, which
  # of them can still be written, and the per-submission entries they report back.
  #
  # Includers set @collection to the embargo collection.
  module EmbargoBundle
    # States whose DataCite document has not been generated yet, so the data behind it can still
    # be corrected. From dc_metadata_uploading onwards the record is either registered with
    # DataCite or on its way there, and a completed publication is a frozen citable record.
    EDITABLE_STATES = [
      Publication::STATE_START,
      Publication::STATE_PENDING,
      Publication::STATE_REVIEWED,
      Publication::STATE_ACCEPTED,
      Publication::STATE_DECLINED,
      Publication::STATE_REVERT,
    ].freeze

    # The bundle itself is past editing once it has been released.
    RELEASED_STATES = [
      Publication::STATE_COMPLETING,
      Publication::STATE_COMPLETED,
      Publication::STATE_PUBLISHED,
      Publication::STATE_RETRACTED,
    ].freeze

    private

    def editable_collection_publication
      col_pub = @collection.publication
      raise ArgumentError, 'This embargo has no publication.' if col_pub.nil?
      raise ArgumentError, "Embargo #{@collection.label} has been released and can no longer be edited." if
        RELEASED_STATES.include?(col_pub.state)

      col_pub
    end

    def editable?(pub)
      EDITABLE_STATES.include?(pub.state)
    end

    # Mirrors EmbargoHelpers#embargo_list: only the roots are submissions, everything below them
    # is reached through the tree.
    def root_publications
      samples = Publication.where(ancestry: '/', element: @collection.samples)
      reactions = Publication.where(ancestry: '/', element: @collection.reactions)
      (samples + reactions).sort_by(&:id)
    end

    def entry(pub)
      { id: pub.element_id, type: pub.element_type, state: pub.state,
        title: pub.element.try(:short_label) }
    end
  end
end
