# frozen_string_literal: true

module Entities
  class CollectionEntity < ApplicationEntity
    expose(
      :descendant_ids,
      :id,
      :is_locked,
      :is_remote,
      :is_shared,
      :is_synchronized,
      :label,
      :permission_level,
      :reaction_detail_level,
      :sample_detail_level,
      :screen_detail_level,
      :shared_by_id,
      :wellplate_detail_level,
      :tabs_segment,
      :inventory_id,
    )

    expose :children, using: 'Entities::CollectionEntity', unless: { shallow: true }
    expose :children_count, if: { shallow: true }
    expose :shared_to, using: 'Entities::UserSimpleEntity'
    expose :shared_users, using: 'Entities::UserSimpleEntity'
    expose :sync_collections_users, using: 'Entities::SyncCollectionsUserEntity'

    private

    def sync_collections_users
      records = object.sync_collections_users
      records = records.includes(:user, :sharer, :collection) unless records.loaded?
      records.reject { |record| record.user.nil? }
    end

    def children
      object.children.ordered
    end

    def children_count
      options[:children_counts]&.fetch(object.id, 0) || object.children.size
    end

    def is_remote
      object.is_shared &&
        (object.shared_by_id != current_user.id)
    end

    def descendant_ids
      return [] if options[:children_counts] && children_count.zero?

      object.descendant_ids
    end

    def shared_to
      return unless object.is_shared

      object.user || User.new
    end
  end
end
