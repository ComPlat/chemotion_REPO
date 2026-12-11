module Repo
  class EmbargoHandler
    # How often to walk to the next free label before giving up. Only concurrent
    # submissions consume attempts, so this is far above what is ever needed.
    MAX_LABEL_ATTEMPTS = 10

    def self.find_or_create_embargo(cid, current_user)
      return Collection.find(cid) unless cid == 0

      # Two submissions of the same user on the same day derive their label from
      # the same query. The first one holds its collection uncommitted for as
      # long as its submission runs, so the second cannot see it, picks the same
      # label, and dies on the dois.suffix unique index — the collection DOI is
      # built from the label. Retrying with the next index resolves that without
      # waiting for the other transaction to commit. Each attempt gets its own
      # savepoint so a losing INSERT takes the half-built bundle with it and
      # leaves the surrounding submission transaction usable.
      attempt = 0
      begin
        attempt += 1
        ActiveRecord::Base.transaction(requires_new: true) do
          create_embargo_bundle(current_user, embargo_label(current_user, attempt))
        end
      rescue ActiveRecord::RecordNotUnique
        retry if attempt < MAX_LABEL_ATTEMPTS
        raise
      end
    rescue StandardError => e
      Repo::EmbargoHandler.logger.error ["[find_or_create_embargo] cid: #{cid}, current_user: #{current_user&.id}", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      raise e
    end

    # The first bundle of the day keeps the bare '<initials>_<date>', later ones
    # are numbered '_2', '_3', ... `attempt` walks past the labels a concurrent
    # submission has already claimed but not yet committed.
    def self.embargo_label(current_user, attempt)
      base = current_user.initials + '_' + Time.now.strftime('%Y-%m-%d')
      # '_' is a single-character wildcard in LIKE and the label is full of them.
      taken = Collection.where('label like ?', "#{Collection.sanitize_sql_like(base)}%").count
      index = taken + attempt
      index > 1 ? "#{base}_#{index}" : base
    end

    def self.create_embargo_bundle(current_user, label)
      chemotion_user = User.chemotion_user
      parent_col = current_user.publication_embargo_collection
      # Compose full ancestry path: parent's ancestry + parent id + '/'
      full_ancestry = (parent_col.ancestry || '/') + parent_col.id.to_s + '/'
      new_embargo_col = Collection.create!(user: chemotion_user, label: label, ancestry: full_ancestry)
      SyncCollectionsUser.find_or_create_by(user: current_user, shared_by_id: chemotion_user.id, collection_id: new_embargo_col.id,
      permission_level: 0, sample_detail_level: 10, reaction_detail_level: 10,
      fake_ancestry: parent_col.sync_collections_users.first.id.to_s)
      #embargo = Embargo.create!(name: new_embargo_col.label, collection_id: new_embargo_col.id, created_by: current_user.id)
      d = Doi.create_for_element!(new_embargo_col)
      Publication.create!(
        state: Publication::STATE_PENDING,
        element: new_embargo_col,
        published_by: current_user.id,
        doi: d,
        taggable_data: { label: new_embargo_col.label, col_doi: d.full_doi },
      )
      new_embargo_col
    end

    # Why the bundle cannot be released, or nil. Checked when the release is requested and again
    # when it runs: in between the bundle can still change. The release itself does not insist on a
    # pending bundle: it marks the bundle released before it submits the entries, and a release
    # that stopped half-way is run again by hand.
    def self.release_error(embargo_collection, col_pub, current_user, require_pending: true)
      label = embargo_collection.label
      return "only the owner of embargo #{label} can perform the release." unless col_pub&.submitted_by?(current_user)

      released = col_pub.state != Publication::STATE_PENDING
      return "Embargo #{label} has already been released." if require_pending && released

      entries_error(embargo_collection)
    end

    def self.entries_error(embargo_collection)
      label = embargo_collection.label
      pub_list = embargo_publications(embargo_collection)
      return "Embargo #{label} release failed, because it has no elements." if pub_list.empty?
      return if pub_list.all? { |pub| pub.state == Publication::STATE_ACCEPTED }

      "Embargo #{label} release failed, because not all elements have been 'accepted'."
    end

    def self.embargo_publications(embargo_collection)
      pub_samples = Publication.where(ancestry: '/', element: embargo_collection.samples).order(updated_at: :desc)
      pub_reactions = Publication.where(ancestry: '/', element: embargo_collection.reactions).order(updated_at: :desc)
      pub_samples + pub_reactions
    end

    # Runs from EmbargoReleaseJob at night; see Repo::EmbargoReleaseRequest.
    def self.release_embargo(embargo_collection_id, user_id)
      embargo_collection = Collection.find(embargo_collection_id)
      return { error: 'Embargo collection not found' } if embargo_collection.nil?

      current_user = User.find(user_id)
      return { error: 'User not found' } if current_user.nil?

      col_pub = embargo_collection.publication
      error = release_error(embargo_collection, col_pub, current_user, require_pending: false)
      return { error: error } if error

      col_pub.reload.update(accepted_at: Time.now.utc)
      col_pub.refresh_embargo_metadata
      pub_list = embargo_publications(embargo_collection)

      scheme_only_list = pub_list.select { |pub| pub.taggable_data['scheme_only']  == true }
      if pub_list.flatten.length == scheme_only_list.flatten.length
        col_pub.update(state: 'scheme_only')
      else
        col_pub.update(state: 'accepted')
      end
      marked_released = true

      pub_list.each do |pub|
        params = { id: pub.element_id, type: pub.element_type }
        Repo::ReviewProcess.new(params, current_user.id, 'release').element_submit(pub)
      end
      Repo::EmbargoHandler.remove_anonymous(embargo_collection)
      Repo::EmbargoHandler.handle_embargo_collections(embargo_collection, current_user)
      case ENV['PUBLISH_MODE']
      when 'production'
        if Rails.env.production?
          ChemotionEmbargoPubchemJob.set(queue: "publishing_embargo_#{embargo_collection.id}").perform_later(embargo_collection.id)
        end
      when 'staging'
        ChemotionEmbargoPubchemJob.perform_now(embargo_collection.id)
      else 'development'
      end
      { message: "Embargo #{embargo_collection.label} has been released" }
    rescue StandardError => e
      Repo::EmbargoHandler.logger.error ["[release_embargo] embargo_collection_id: #{embargo_collection_id}, user_id: #{user_id}", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      Message.create_msg_notification(
        channel_id: Channel.find_by(subject: Channel::SUBMITTING)&.id,
        message_from: User.find_by(name_abbreviation: 'CHI')&.id,
        autoDismiss: 5,
        message_content: { 'data': "release_embargo exception, User: [#{user_id}], embargo_collection_id: [#{embargo_collection_id}], got error, #{e.message}" },
      )
      # aborted: the bundle was marked released before the error, so it cannot be requested again;
      # an administrator completes it. Before that, it is still pending and can be.
      marked_released ? { error: e.message, aborted: true } : { error: e.message }
    end

    def self.delete(embargo_collection_id, user_id)
      embargo_collection = Collection.find(embargo_collection_id)
      return { error: 'Embargo collection not found' } if embargo_collection.nil?

      current_user = User.find(user_id)
      return { error: 'User not found' } if current_user.nil?

      element_cnt = embargo_collection.samples.count + embargo_collection.reactions.count
      if element_cnt.positive?
        { error: "Delete Embargo #{embargo_collection.label} deletion failed: the collection is not empty. Please refresh your page."}
      else
        Repo::EmbargoHandler.remove_anonymous(embargo_collection)
        Repo::EmbargoHandler.remove_embargo_collection(embargo_collection)
        { message: "Embargo #{embargo_collection.label} has been deleted" }
      end
    rescue StandardError => e
      Repo::EmbargoHandler.logger.error ["[delete embargo] embargo_collection_id: #{embargo_collection_id}, user_id: #{user_id}", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      { error: e.message }
    end

    ### private methods

    def self.remove_anonymous(col)
      anonymous_ids = col.sync_collections_users.joins("INNER JOIN users on sync_collections_users.user_id = users.id")
      .where("users.type='Anonymous'").pluck(:user_id)
      anonymous_ids.each do |anonymous_id|
        anonymous = Anonymous.find(anonymous_id)
        anonymous.sync_in_collections_users.destroy_all
        anonymous.collections.each { |c| c.really_destroy! }
        anonymous.really_destroy!
      end
    rescue StandardError => e
      Repo::EmbargoHandler.logger.error ["[remove_anonymous] col_id: #{col&.id}", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
    end

    def self.remove_embargo_collection(col)
      col&.publication&.really_destroy!
      col&.sync_collections_users&.destroy_all
      col&.really_destroy!
    end

    # Move the released bundle under the user's 'Published Elements' collection.
    #
    # Through `parent:` rather than a hand-written ancestry string: ancestry 4.x
    # stores materialized_path2 ('/<grandparent>/<parent>/'). The bare '<id>' this
    # used to write is the pre-4.x shape, and `update_columns` let it past the
    # format validation. Such a bundle never matches the "ancestry LIKE '%/<id>/%'"
    # lookups the publication search runs, so it vanishes from the embargo facet.
    def self.handle_embargo_collections(col, current_user)
      published_col = current_user.published_collection
      raise "no 'Published Elements' collection for user #{current_user.id}" if published_col.nil?

      col.update!(parent: published_col)
      sync_emb_col = col.sync_collections_users.where(user_id: current_user.id)&.first
      sync_published_col = SyncCollectionsUser.joins("INNER JOIN collections ON collections.id = sync_collections_users.collection_id ")
                                              .where("collections.label='Published Elements'")
                                              .where("sync_collections_users.user_id = #{current_user.id}").first
      sync_emb_col.update_columns(fake_ancestry: sync_published_col.id)
    rescue StandardError => e
      Repo::EmbargoHandler.logger.error ["[handle_embargo_collections] col_id: #{col&.id}", e.message, *e.backtrace].join($INPUT_RECORD_SEPARATOR)
      raise e
    end

    def self.logger
      @@embargo_logger ||= Logger.new(Rails.root.join('log/embargo.log')) # rubocop:disable Style/ClassVars
    end

  end
end

