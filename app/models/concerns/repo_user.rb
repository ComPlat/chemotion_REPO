# frozen_string_literal: true

module RepoUser
  extend ActiveSupport::Concern

  # Chemotion Repository: Anonymous users should not get an "All" collection.
  module Overrides
    def create_all_collection
      return if self.type == 'Anonymous'

      super
    end

    # The ELN creates a locked 'chemotion-repository.net' collection here, used to push
    # data *to* the repository -- meaningless on the repository itself. Replace it with
    # the repository's own locked collections plus the publication collections shared
    # from the chemotion system user. Intentionally does not call `super`: the ELN's
    # collection would otherwise also be created, colliding at position 1.
    def create_chemotion_public_collection
      return unless type == 'Person'

      Collection.find_or_create_by(user: self, label: 'ELN Gate', is_locked: true, position: 1)
      Collection.find_or_create_by(user: self, label: 'My Data', is_locked: true, position: 2)

      # No system user yet (fresh instance, or a test that does not seed it): the
      # publication collections are shared *from* that user, so there is nothing to
      # share. Skip rather than blow up on `User.chemotion_user.id`.
      return if User.chemotion_user.nil?

      share_publication_collections(publication_system_collections)
    end

    # The account types the repository mints itself, and the `name_abbr_config` key that
    # sizes each one. Both handles are generated rather than chosen -- "e<random 0..9998>"
    # for an Anonymous reviewer, "c<random 0..9998>" for a Collaborator author -- so they
    # run 2 to 5 characters and the ELN's `length_default` (2-3) would reject most of them.
    #
    # The pre-split repository model sized Collaborator off `length_device`, which was a
    # copy-paste: the two have nothing to do with each other, and tuning device handles
    # should not silently resize author handles. `length_collaborator` is its own key; a
    # deployment that has not added it falls back to the 2-5 default below, which covers
    # every handle the generator can produce.
    GENERATED_ABBREVIATION_LENGTH_KEYS = {
      'Anonymous' => :length_anonymous,
      'Collaborator' => :length_collaborator,
    }.freeze

    # The ELN sizes name abbreviations for Group, Device and "everything else", where
    # "everything else" means a human-chosen handle. Everything it does not know about
    # falls through to `super`.
    def name_abbreviation_length
      config_key = GENERATED_ABBREVIATION_LENGTH_KEYS[type]
      return super if config_key.nil?

      min_val = name_abbr_config[config_key]&.first || 2
      max_val = name_abbr_config[config_key]&.last || 5
      return if name_abbreviation.to_s.length.between?(min_val, max_val)

      errors.add(:name_abbreviation, "has to be #{min_val} to #{max_val} characters long")
    end

    private

    # The chemotion system user's publication collections, created on first use.
    def publication_system_collections
      sys_user = User.chemotion_user
      {
        reviewing: reviewing_collection || sys_collection(sys_user, 'Reviewing', 'Reviewing Publication from'),
        pending: pending_collection || sys_collection(sys_user, 'Pending Publications', 'Pending Publication from'),
        versions: versions_collection || sys_collection(sys_user, 'New Versions', 'New Versions from'),
        published: published_collection || sys_collection(sys_user, 'Published Elements', 'Published by'),
        embargoed: publication_embargo_collection ||
          sys_collection(sys_user, 'Embargoed Publications', 'Embargoed Publications from'),
      }
    end

    # `parent:` rather than a hand-built `ancestry` string: ancestry 4.x stores
    # materialized_path2 ("/<id>/"), so the bare "<id>" the ELN Gate code used to pass
    # no longer validates.
    def sys_collection(sys_user, label, root_label)
      root = Collection.find_or_create_by(user_id: sys_user.id, label: root_label)
      Collection.create!(user: sys_user, label: label, parent: root)
    end

    # Share the system collections into the user's locked "with <sys>" root. Level 3 is
    # write access for the collections the user acts in; the rest are read-only (0).
    def share_publication_collections(sys)
      sys_user = User.chemotion_user
      root = Collection.find_or_create_by(
        label: "with #{sys_user.name_abbreviation}", user: self,
        shared_by_id: sys_user.id, is_locked: true, is_shared: true
      )

      [
        [Collection.public_collection_id, 0],
        [Collection.scheme_only_reactions_collection&.id, 0],
        [sys[:published].id, 0],
        [sys[:pending].id, 0],
        [sys[:versions].id, 3],
        [sys[:reviewing].id, 3],
        [sys[:embargoed].id, 0],
      ].each do |collection_id, permission_level|
        next if collection_id.nil?

        SyncCollectionsUser.find_or_create_by(
          user: self, shared_by_id: sys_user.id, collection_id: collection_id,
          permission_level: permission_level, sample_detail_level: 10,
          reaction_detail_level: 10, fake_ancestry: root.id.to_s
        )
      end
    end
  end

  included do
    prepend Overrides
    has_many :users_collaborators, foreign_key: :user_id
    has_many :collaborators, through: :users_collaborators, source: :user
    has_many :external_tokens, foreign_key: :created_by, dependent: :destroy
    validate :orcid_checker, on: :create

    # The ELN only runs `set_account_active` for `Person`, leaving `account_active` NULL
    # for every other type -- and `active_for_authentication?` (`super && account_active`)
    # reads NULL as inactive, so the account cannot log in. `Anonymous` accounts are
    # minted by the repository itself to hand an external reviewer access to an embargo
    # bundle, so they must be usable the moment they exist. Unlike a self-registered
    # `Person`, they are never subject to `DEVISE_NEW_ACCOUNT_INACTIVE`: there is no
    # admin approval step for an account the system just issued and mailed out.
    before_create :activate_anonymous_account, if: proc { |user| user.type == 'Anonymous' }
  end

  def activate_anonymous_account
    self.account_active = true
  end

  class_methods do
    def chemotion_user
      find_by(email: ENV['SYS_EMAIL'])
    end


    def is_public
      self.find_by(email: ENV['SYS_EMAIL'])
    end

    def embargo_viewer_ids
      (ENV['EMBARGO_VIEWER'] || '').split(',').map(&:to_i)
    end

    def reviewer_ids
      (ENV['REVIEWERS'] || '').split(',').map(&:to_i)
    end

    # Repository administrators: may maintain other users' affiliations (Chemotion::RepoAdminAPI).
    def repo_admin_ids
      ENV.fetch('REPO_ADMIN', '').split(',').map(&:strip).reject(&:empty?).map(&:to_i)
    end
  end

  def is_repo_admin # rubocop:disable Naming/PredicatePrefix, Naming/PredicateMethod
    self.class.repo_admin_ids.include?(id)
  end

  def is_embargo_viewer
    (ENV['EMBARGO_VIEWER'] || '').split(",").include?(self.id.to_s)
  end


  def is_reviewer
    (ENV['REVIEWERS'] || '').split(",").include?(self.id.to_s)
  end

  def is_article_editor
    (ENV['NEWSROOM_EDITOR'] || '').split(",").include?(self.id.to_s)
  end

  def is_howto_editor
    (ENV['HOWTO_EDITOR'] || '').split(",").include?(self.id.to_s)
  end


  def group_leads
    User.joins("INNER JOIN users_collaborators ON users_collaborators.collaborator_id = users.id")
    .where(users_collaborators: { user_id: id, is_group_lead: true }).distinct
  end

  def orcid_checker
    return if orcid.nil?

    result = Chemotion::OrcidService.record_person(orcid)
    oc_given_names = result&.person&.given_names&.strip
    oc_family_name = result&.person&.family_name&.strip

    if result.nil?
      errors.add(:orcid, ' does not exist! Please check.')
    elsif oc_given_names&.casecmp(first_name.strip) != 0 || oc_family_name&.casecmp(last_name.strip) != 0
      errors.add(:orcid, " #{orcid} belongs to #{oc_given_names} #{oc_family_name} (first name: #{oc_given_names}, last_name: #{oc_family_name})! Please check.")
    end
  end

  def orcid
    providers&.fetch('orcid', nil) if respond_to?(:providers)
  end

  def pending_collection
    su_id = User.chemotion_user.id
    Collection.joins(
      "INNER JOIN sync_collections_users ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{self.id}")
      .where("sync_collections_users.permission_level = 0 and sync_collections_users.fake_ancestry is not null")
      .where("collections.label = 'Pending Publications'").first
  end

  def versions_collection
    su_id = User.chemotion_user.id
    Collection.joins(
      "INNER JOIN sync_collections_users ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{self.id}")
      .where("collections.label = 'New Versions'").first
  end

  def version_sync_collection
    su_id = User.chemotion_user.id
    SyncCollectionsUser.joins(
      "INNER JOIN collections ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{id}")
      .where("collections.label = 'New Versions'").first
  end

  def reviewing_collection
    su_id = User.chemotion_user.id
    Collection.joins(
      "INNER JOIN sync_collections_users ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{self.id}")
      .where("collections.label = 'Reviewing'").first
  end

  def sync_reviewing_collection
    su_id = User.chemotion_user.id
    SyncCollectionsUser.joins(
      "INNER JOIN collections ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{self.id}")
      .where("collections.label = 'Reviewing'").first
  end


  def sync_element_to_review_collection
    su_id = User.chemotion_user.id
    SyncCollectionsUser.joins(
      "INNER JOIN collections ON " +
      "sync_collections_users.collection_id = collections.id")
      .where("sync_collections_users.shared_by_id = #{su_id}")
      .where("sync_collections_users.user_id = #{self.id}")
      .where("collections.label = 'Element To Review'").first
  end

  def find_or_create_grouplead_collection
    chemotion_user = User.chemotion_user
    sys_review_from = Collection.find_or_create_by(user_id: chemotion_user.id, label: 'Group Lead Review from', is_locked: true, is_shared: false)
    # Create through the `children` association so ancestry is set in the gem's own
    # format. A hand-built `ancestry: "#{sys_review_from.id}"` string is the pre-4.x
    # materialized_path shape; ancestry 4.x (materialized_path2, "/<id>/") rejects it as
    # invalid, so find_or_create_by would silently return an unsaved record.
    sys_review_collection = sys_review_from.children.find_or_create_by(user: chemotion_user, label: 'Group Lead Review', shared_by_id: id)

    col_attributes = {
      user: self,
      shared_by_id: chemotion_user.id,
      is_locked: true,
      is_shared: true
    }

    rc = Collection.find_by(col_attributes)
    unless rc.nil?
      SyncCollectionsUser.find_or_create_by(user: self, shared_by_id: chemotion_user.id, collection_id: sys_review_collection.id,
        permission_level: 3, sample_detail_level: 10, reaction_detail_level: 10, fake_ancestry: rc.id.to_s)
    end
    sys_review_collection
  end

  def published_collection
    su_id = User.chemotion_user.id
    Collection.joins("INNER JOIN sync_collections_users ON sync_collections_users.collection_id = collections.id")
              .where("sync_collections_users.shared_by_id = #{su_id}")
              .where("sync_collections_users.user_id = #{self.id}")
              .where("collections.label = 'Published Elements'").first
  end

  def sync_published_collection
    SyncCollectionsUser.joins("INNER JOIN collections on collections.id = sync_collections_users.collection_id")
              .where("sync_collections_users.user_id = #{self.id}")
              .where("collections.id = #{Collection.public_collection_id}").first

  end

  def publication_embargo_collection
    su_id = User.chemotion_user.id
    Collection.joins("INNER JOIN sync_collections_users ON sync_collections_users.collection_id = collections.id")
              .where("sync_collections_users.shared_by_id = #{su_id}")
              .where("sync_collections_users.user_id = #{self.id}")
              .where("collections.label = 'Embargoed Publications'").first
  end

  def all_collection
    Collection.where(user: self, label: 'All', is_locked: true, position: 0)&.first
  end

  def confirm(*args)
    was_confirmed = confirmed_at.present?
    super
    send_welcome_email if %w[Person].include?(self.type) && !was_confirmed
  end


end
