# == Schema Information
#
# Table name: publications
#
#  id                    :integer          not null, primary key
#  accepted_at           :datetime
#  ancestry              :string           default("/"), not null
#  deleted_at            :datetime
#  dois                  :jsonb
#  element_type          :string
#  metadata              :jsonb
#  metadata_xml          :text
#  oai_metadata_xml      :text
#  original_element_type :string
#  published_at          :datetime
#  published_by          :integer
#  review                :jsonb
#  state                 :string
#  taggable_data         :jsonb
#  created_at            :datetime
#  updated_at            :datetime
#  concept_id            :integer
#  doi_id                :integer
#  element_id            :integer
#  original_element_id   :integer
#
# Indexes
#
#  index_publications_element_type_state  (element_type,state)
#  index_publications_on_ancestry         (ancestry)
#  index_publications_on_published_at     (published_at)
#  publications_element_idx               (element_type,element_id,deleted_at)
#
require 'erubi'

class Publication < ActiveRecord::Base
  # Net::FTP#puttextcontent lives in config/initializers/net_ftp.rb — defining
  # it here shadowed the stdlib class instead of reopening it.

  acts_as_paranoid
  include MetadataJsonld
  include JsonLdFile
  include EmbargoCol
  include DataCitePublisher
  include DataCiteFundingReferences
  has_ancestry
  belongs_to :element, polymorphic: true
  belongs_to :original_element, polymorphic: true, optional: true
  belongs_to :doi
  # Always defined: whether a publication is versioned is decided at runtime (#concept_versioned?),
  # and with versioning off no publication has a concept_id.
  belongs_to :concept, optional: true

  STATE_START = 'start'

  STATE_DC_METADATA_UPLOADING = 'dc_metadata_uploading'
  STATE_DC_METADATA_UPLOADED = 'dc_metadata_uploaded'

  # STATE_DC_METADATA_ANALYSES_UPLOADING = 'dc_metadata_analyses_uploading'
  # STATE_DC_METADATA_ANALYSES_UPLOADED = 'dc_metadata_analyses_uploaded'

  STATE_DC_DOI_REGISTERING = 'dc_doi_registering'
  STATE_DC_DOI_REGISTERED = 'dc_doi_registered'

  STATE_PUBCHEM_REGISTERING = 'pubchem_registering'
  STATE_PUBCHEM_REGISTERED = 'pubchem_registered'

  # STATE_DC_DOI_MINT_ANALYSES_START = 'dc_doi_mint_analyses_start'
  # STATE_DC_DOI_MINT_ANALYSES_DONE = 'dc_doi_mint_analyses_done'

  STATE_COMPLETING = 'completing'
  STATE_COMPLETED = 'completed'
  STATE_PUBLISHED = 'published'

  STATE_ACCEPTED = 'accepted'
  STATE_PENDING = 'pending'
  STATE_DECLINED = 'declined'
  STATE_REVIEWED = 'reviewed'
  STATE_REVERT = 'revert'
  STATE_RETRACTED = 'retracted'

  # Publications with a registered DOI to offer: all but scheme-only reactions and what is under them.
  scope :not_scheme_only, -> { where("COALESCE(publications.taggable_data->>'scheme_only', 'false') <> 'true'") }

  # The licences a submitter can choose; rights_data maps each to its DataCite rights.
  LICENSES = ['CC BY-SA', 'CC BY', 'CC0', 'No License'].freeze
  # From the most open licence to the most restrictive.
  LICENSES_BY_RESTRICTION = ['CC0', 'CC BY', 'CC BY-SA', 'No License'].freeze

  # A submission without a licence has the default CC BY-SA (see rights_data).
  def self.effective_license(license)
    license.presence || 'CC BY-SA'
  end

  # An embargo bundle states the most restrictive licence of its submissions, so its DOI never
  # grants more than one of them allows. A licence that is not offered counts as 'No License'.
  # nil for no submissions.
  def self.most_restrictive_license(licenses)
    licenses.map { |l| effective_license(l) }
            .max_by { |l| LICENSES_BY_RESTRICTION.index(l) || LICENSES_BY_RESTRICTION.size }
            &.then { |l| LICENSES_BY_RESTRICTION.include?(l) ? l : 'No License' }
  end

  # Callback to automatically upload to nmrXiv when publication is completed
  # after_update :trigger_nmrxiv_upload, if: :state_changed_to_completed?

  # Whatever serializes a publication (an entity exposing it, to_json in an
  # API response) leaves the curation data out of the review blob, unless the
  # caller names a reviewer: serializable_hash(review_for: user_id).
  # serializable_hash(without_review: true) leaves the whole blob out (see #seen_by).
  def serializable_hash(options = nil)
    hash = super
    return hash unless hash['review'].is_a?(Hash)

    hash['review'] = if options&.dig(:without_review)
                       {}
                     else
                       Repo::Curation.strip(hash['review'], options&.dig(:review_for))
                     end
    hash
  end

  # The review - its history, and the older reviewComments, comments and feedback keys - holds
  # what the reviewers, the submitters and the group leaders the submitter named wrote to each
  # other, so it is for them alone: a reviewer, or, as the root publication (the submission)
  # records them, one of its submitters (#submitted_by?) or a group leader in review['reviewers'].
  # Nobody else gets it, logged in or not: not the anonymous account a submitter generates for an
  # embargo bundle, a collaborator the element is shared with, an embargo viewer, or a reader of
  # the published page.
  def review_visible_to?(user)
    return false if user.nil?
    return true if User.reviewer_ids.include?(user.id)

    submission = root
    submission.submitted_by?(user) || Array(submission.review&.dig('reviewers')).include?(user.id)
  end

  # The publication as an API response hands it to `user`: without its review blob unless that
  # is for them (#review_visible_to?).
  def seen_by(user)
    review_visible_to?(user) ? self : serializable_hash(without_review: true)
  end

  # Whether `user` submitted this publication: as its publisher, or as a co-submitter
  # named in its review.
  def submitted_by?(user)
    return false if user.nil?

    published_by == user.id || Array(review&.dig('submitters')).include?(user.id)
  end

  def embargoed?(root_publication = root)
    pe_col = User.with_deleted.find(root_publication.published_by).publication_embargo_collection
    child_ids = pe_col ? pe_col.children.pluck(:id) : []
    embargo_col = root_publication.element.collections.select { |c| child_ids.include?(c.id) }
    embargo_col.present? ? true : false
  end

  # Moving publication element to collections according to publication state

  def update_state(new_state)
    update_columns(state: new_state)
    descendants.each { |d| d.update_columns(state: new_state) }
    update_columns(accepted_at: Time.now.utc) if new_state == Publication::STATE_ACCEPTED
    descendants.each { |d| d.update_columns(accepted_at: Time.now.utc) } if new_state == Publication::STATE_ACCEPTED

    process_element(new_state)
  end

  def process_element(new_state = state)
    case new_state
    when Publication::STATE_PENDING
      move_to_pending_collection
      group_review_collection
    when Publication::STATE_REVIEWED
      move_to_review_collection
      group_review_collection
    when Publication::STATE_ACCEPTED
      move_to_accepted_collection
      group_review_collection
      publish_user_labels
    when Publication::STATE_DECLINED
      if element&.tag&.taggable_data['previous_version'].nil?
        declined_reverse_original_element
        declined_move_collections
        group_review_collection
      end
    end
  end

  # WARNING: for STATE_ACCEPTED the method does more than just notify users (see ChemotionRepoPublishingJob)
  # TODO: separate publishing responsability
  def process_new_state_job(new_state = state, current_user_id = 0)
    method = if ENV['PUBLISH_MODE'] == 'production' && Rails.env.production?
               :perform_later
             elsif ENV['PUBLISH_MODE'] == 'staging'
               :perform_now
             end
    return unless method

    queue_name = new_state.to_s
    klass = if new_state == Publication::STATE_ACCEPTED && !embargoed?
              queue_name = 'publishing'
              ChemotionRepoPublishingJob
            else
              ChemotionRepoReviewingJob
            end
    klass.set(queue: "#{queue_name} #{id}").send(method, id, new_state, current_user_id)
  end

  def publish_user_labels
    tag = element&.tag
    return if tag.nil?

    data = tag.taggable_data || {}
    return if data['user_labels'].blank?

    public_labels = UserLabel.where(id: data['user_labels'], access_level: 2).pluck(:id)
    data['user_labels'] = public_labels
    tag.save!

    pub_data = taggable_data || {}
    pub_data['user_labels'] = public_labels
    update_columns(taggable_data: pub_data)
  end

  def update_user_labels(user_labels, current_user_id)
    data = taggable_data || {}
    private_labels = UserLabel.where(id: data['user_labels'], access_level: [0, 1]).where.not(user_id: current_user_id).pluck(:id)
    data['user_labels'] = ((user_labels || []) + private_labels)&.uniq
    update_columns(taggable_data: data)
  end

  # remove publication element from editable collections
  def move_to_accepted_collection
    pub_user = User.with_deleted.find(published_by)
    return false unless pub_user && element
    return true unless embargoed?

    ## do not move if in reviewing, but why ???
    # reviewing_col = element.collections.where(id: pub_user.reviewing_collection.id).pluck(:id)
    # return false if reviewing_col.present?

    case element_type
    when 'Sample'
      CollectionsSample
    when 'Reaction'
      CollectionsReaction
    end.move_to_collection(
      element.id,
      element.collections.where(
        id: [pub_user.pending_collection.id, pub_user.reviewing_collection.id]
      ).pluck(:id) + Collection.element_to_review_collection.pluck(:id),
      [Collection.embargo_accepted_collection&.id]
    )
  end

  # move publication element from reviewer editable collection to submitter editable collection
  # move publication element from submitter readable collection to reviewer readable collection
  def move_to_review_collection
    pub_user = User.with_deleted.find(published_by)
    return false unless pub_user && element

    case element_type
    when 'Sample'
      CollectionsSample
    when 'Reaction'
      CollectionsReaction
    end.move_to_collection(
      element.id,
      [pub_user.pending_collection.id] + Collection.element_to_review_collection.pluck(:id),
      [pub_user.reviewing_collection.id] + Collection.reviewed_collection.pluck(:id)
    )
  end

  def move_to_pending_collection
    pub_user = User.with_deleted.find(published_by)
    return false unless pub_user && element
    case element_type
    when 'Sample'
      CollectionsSample
    when 'Reaction'
      CollectionsReaction
    end.move_to_collection(
      element.id,
      [pub_user.reviewing_collection.id, Collection.embargo_accepted_collection&.id] + Collection.reviewed_collection.pluck(:id),
      [pub_user.pending_collection.id] + Collection.element_to_review_collection.pluck(:id)
    )
  end

  def declined_reverse_original_element
    oet = original_element&.tag
    oet&.taggable_data&.delete('publish_pending')
    oet&.taggable_data&.delete('public_reaction') if element_type == 'Reaction'
    oet&.taggable_data&.delete('public_sample') if element_type == 'Sample'
    oet&.save!
    original_element&.analyses&.each do |a|
      a.reload
      a.tag&.taggable_data&.delete('public_analysis') && a.tag.save!
      a.extended_metadata&.delete('public_analysis') && a.save!
    end
    declined_reverse_original_reaction_elements
  end

  def group_review_collection
    pub_user = User.with_deleted.find(published_by)
    return false unless pub_user && element

    group_reviewers = review && review['reviewers']
    reviewers = User.where(id: group_reviewers, type: 'Person') if group_reviewers.present?
    return false if reviewers&.empty?

    reviewers&.each do |user|
      ## user = User.find(gl_id)
      col = user.find_or_create_grouplead_collection
      case element_type
      when 'Sample'
        CollectionsSample
      when 'Reaction'
        CollectionsReaction
      end.create_in_collection([element.id], [col.id])
    end

  end

  def declined_reverse_original_reaction_elements
    element_type == 'Reaction' && original_element&.samples&.each do |s|
      spp = s.tag&.taggable_data&.delete('publish_pending')
      sps = s.tag&.taggable_data&.delete('public_sample')
      s.tag&.save! unless spp.nil? && sps.nil?
      original_element&.analyses&.each do |a|
        a.reload
        a.tag&.taggable_data&.delete('public_analysis') && a.tag.save!
        a.extended_metadata&.delete('public_analysis') && a.save!
      end
    end
  end

  def declined_move_collections
    all_col_id = User.with_deleted.find(published_by).all_collection&.id
    return unless element && all_col_id

    col_ids = element&.collections&.pluck(:id)
    et = element.tag
    et.taggable_data = et.taggable_data.merge(decline: true)
    tag_pub = et.taggable_data&.delete('publication')
    et.save!
    case element_type
    when 'Reaction'
      CollectionsReaction
    when 'Sample'
      CollectionsSample
    end.move_to_collection(element_id, col_ids, all_col_id)
  end

  # NB: ?NOT USED? Was it meant for declining/rejecting publication
  # NB: was Moved to model from ChemotionRepoReviewingJob
  # TODO: move this to publising concern ?
  # def release_original_element
  #   ot = original_element&.tag&.taggable_data&.delete("publish_#{element_type.downcase}")
  #   original_element.tag.save! unless ot.nil?
  #
  #   case element_type
  #   when 'Sample'
  #     clear_orig_analyses(original_element)
  #   when 'Reaction'
  #     clear_orig_analyses(original_element)
  #     original_element&.samples&.each do |s|
  #       t = s.tag&.taggable_data&.delete('publish_sample')
  #       s.tag.save! unless t.nil?
  #       clear_orig_analyses(s)
  #     end
  #   end
  # end

  # TODO: mv this to publishing concern ??
  # def clear_orig_analyses(el = element)
  #   el&.analyses&.each do |a|
  #     t = a.tag&.taggable_data&.delete('publish_analysis')
  #     a.tag.save! unless t.nil?
  #   end
  # end

  def publication_logger
    @@publication_logger ||= Logger.new(File.join(Rails.root, 'log', 'publication.log'))
  end

  def self.repository_logger
    @@repository_logger ||= Logger.new(Rails.root.join('log/repository.log'))
  end

  def doi_bag
    d = doi
    case element_type
    when 'Collection'
      dois = {
        collection: {
          DOI: d.full_doi,
          suffix: d.suffix,
          inchikey: d.inchikey,
          count: d.molecule_count
        },
        element_dois: {}
      }
      eids = taggable_data["eids"]
      eids.each do |eid|
        sp = Publication.find(eid)
        sd = sp.doi
        dois[:element_dois][sp.element_id.to_s] = {
          DOI: sd.full_doi,
          suffix: sd.suffix,
          type: sd.analysis_type,
          count: sd.analysis_count
        }
      end
    when 'Sample'
      dois = {
        sample: {
          DOI: d.full_doi,
          suffix: d.suffix,
          inchikey: d.inchikey,
          count: d.molecule_count
        },
        analyses_dois: {}
      }
      # ordered: the document is compared with the stored one, and must not change by itself
      children.order(:id).each do |a|
        d = a.doi
        dois[:analyses_dois][a.element_id.to_s] = {
          DOI: d.full_doi,
          suffix: d.suffix,
          type: d.analysis_type,
          count: d.analysis_count
        }
      end
    when 'Reaction'
      dois = {
        reaction: {
          DOI: d.full_doi,
          suffix: d.suffix,
          inchikey: d.inchikey,
          count: d.molecule_count
        },
        analyses_dois: {}
      }
      children.where(element_type: 'Container').order(:id).each do |a|
        d = a.doi
        dois[:analyses_dois][a.element_id.to_s] = {
          DOI: d.full_doi,
          suffix: d.suffix,
          type: d.analysis_type,
          count: d.analysis_count
        }
      end
      dois['samples'] = {}
      children.where(element_type: 'Sample').order(:id).each do |new_sample|
        d = new_sample.doi
        if d
        dois['samples'][new_sample.element_id.to_s] = {
          sample: {
            DOI: d.full_doi,
            suffix: d.suffix,
            inchikey: d.inchikey,
              count: d.molecule_count
          },
            analyses_dois: {}
        }
        end
      end
    when 'Container'
      parent_doi = parent.doi
      dois = {
        analysis: {
          DOI: d.full_doi,
          suffix: d.suffix,
          inchikey: d.inchikey,
          count: d.molecule_count
        },
        parent_element: {
          DOI: parent_doi.full_doi,
          suffix: parent_doi.suffix,
          inchikey: parent_doi.inchikey,
          count: parent_doi.molecule_count
        }
      }
    end
    return  dois
  end

  def scheme_only
    taggable_data && taggable_data['scheme_only'] == true ? true : false
  end

  # The DOI to show for this publication: none for a scheme-only one (its reaction and
  # anything under it), whose reserved DOI is never registered (see #datacite_enabled?).
  def public_doi
    doi unless scheme_only
  end

  # The publication as the API hands it to `viewer` (see #seen_by): a scheme-only one also
  # without its reserved DOI, which its stored DataCite XML names too. Built from its attributes,
  # that one leaves the curation data out itself, as #serializable_hash does.
  def public_record(viewer: nil)
    return seen_by(viewer) unless scheme_only

    record = attributes.except('metadata_xml', 'oai_metadata_xml').merge('taggable_data' => public_taggable_data)
    record.merge('review' => review_visible_to?(viewer) ? Repo::Curation.strip(record['review'], viewer.id) : {})
  end

  def public_taggable_data
    scheme_only ? (taggable_data || {}).except('doi') : taggable_data
  end

  def rights_data
    rights = {
      schemeURI: 'https://spdx.org/licenses/',
      rightsIdentifierScheme: 'SPDX',
      rightsIdentifier: 'CC-BY-SA-4.0',
      rightsURI: 'https://creativecommons.org/licenses/by-sa/4.0/',
      rightsName: 'Attribution-ShareAlike 4.0 International (CC BY-SA 4.0)'
    }
    license = license_tag
    if license.present?
      case license
      when 'CC BY'
        rights[:rightsIdentifier] = 'CC-BY-4.0'
        rights[:rightsURI] = 'https://creativecommons.org/licenses/by/4.0/'
        rights[:rightsName] = 'Attribution 4.0 International (CC BY 4.0)'
      when 'CC0'
        rights[:rightsIdentifier] = 'CC0-1.0'
        rights[:rightsURI] = 'https://creativecommons.org/publicdomain/zero/1.0/'
        rights[:rightsName] = 'CC0 1.0 Universal'
      when 'No License'
        rights[:rightsIdentifier] = ''
        rights[:rightsURI] = ''
        rights[:rightsName] = ''
        rights[:schemeURI] = ''
        rights[:rightsIdentifierScheme] = ''
      end
    end
    rights
  end

  # An embargo bundle has no licence of its own, only its elements have one,
  # so it must not claim the repository default.
  def license_tag
    license = taggable_data&.dig('license')
    license.blank? && element_type == 'Collection' ? 'No License' : license
  end

  def datacite_metadata_xml(for_concept: false)
    # Debug info
    Rails.logger.debug("Starting datacite_metadata_xml method")

    if parent.nil? && %w[Sample Reaction].include?(element_type)
      coly = element.collections.where(
        <<~SQL
          collections.id in (select element_id from publications pub where element_type = 'Collection' and element_id = collections.id)
        SQL
      ).last
      cdoi = coly.publication&.doi&.full_doi if coly.present?
    end

    parent_element = parent&.element
    literals = ActiveRecord::Base.connection.exec_query(literals_sql(element_id, element_type))

    fundings = []
    if %w[Sample Reaction Collection].include?(element_type)
      fundings = element.fundings&.order(:created_at, :id)&.to_a || []
      if %w[Sample Reaction].include?(element_type)
        embargo = Repo::FetchHandler.publication_collection_by_element(element_type, element_id)
        embargo_fundings = embargo&.fundings&.order(:created_at, :id)&.to_a || []
        fundings = embargo_fundings + fundings
      end
    end
    if fundings.any?
      fundings = fundings.map { |f| f.metadata.transform_keys(&:to_sym) }
    end

    if concept_versioned?
      if for_concept
        versions = Publication.where(concept: self.concept).order(:id)
        # DataCite takes the DOI to update from <identifier>: without this the
        # concept document overwrote the version's own metadata.
        concept_doi = self.concept.doi.full_doi
      else
        concept = self.concept

        previous_version_element_id = element.tag.taggable_data.dig('previous_version', 'id')
        unless previous_version_element_id.nil?
          previous_version = Publication.find_by(element_type: element_type, element_id: previous_version_element_id)
        end

        new_version_element_id = element.tag.taggable_data.dig('new_version', 'id')
        unless new_version_element_id.nil?
          new_version = Publication.find_by(element_type: element_type, element_id: new_version_element_id)
        end
      end

      metadata_obj = OpenStruct.new(
        pub: self,
        element: element,
        pub_tag: taggable_data,
        dois: doi_bag,
        parent_element: parent_element.presence,
        concept: concept,
        concept_doi: concept_doi,
        versions: versions,
        previous_version: previous_version,
        new_version: new_version, ## previous_version_doi: previous_version_doi,
        rights: rights_data,
        lits: literals,
        col_doi: cdoi,
        cust_sample: cust_sample,
      )
    else
      metadata_obj = OpenStruct.new(
        pub: self,
        element: element,
        pub_tag: taggable_data,
        dois: doi_bag,
        parent_element: parent_element.presence,
        new_version: new_version, ## previous_version_doi: previous_version_doi,
        rights: rights_data,
        lits: literals,
        col_doi: cdoi,
        cust_sample: cust_sample,
      )
    end
    metadata_obj[:fundings] = fundings if fundings.present?
    metadata_obj.extend(DataCitePublisher)
    metadata_obj.extend(DataCiteFundingReferences)
    metadata_obj.extend(DataCiteResourceDetails)
    erb_file = if element_type == 'Container'
                 "app/publish/datacite_metadata_#{parent_element.class.name.downcase}_#{element_type.downcase}.html.erb"
               else
                 "app/publish/datacite_metadata_#{element_type.downcase}.html.erb"
               end

    Rails.logger.debug("Using template: #{erb_file}")

    # Create ERB object and process template with better error handling
    template_path = File.join(Rails.root, erb_file)
    begin
      template_content = File.read(template_path)
      # Escaping engine: DataCite rejects the whole document with a 422 when user
      # text (affiliation, funder name, NMR description, literature URL) carries a
      # raw &, < or >. <%= %> is escaped here; the few tags that emit markup of
      # their own use <%== %>.
      template_src = Erubi::Engine.new(template_content, escape: true, trim: false).src

      # Return processed template
      result = eval(template_src, metadata_obj.instance_eval { binding }, template_path) # rubocop:disable Security/Eval
      Rails.logger.debug("Finished datacite_metadata_xml method")
      result
    rescue SyntaxError => e
      # Log the exact error and where it occurred
      Rails.logger.error("SyntaxError in ERB template: #{erb_file}")
      Rails.logger.error("Error message: #{e.message}")
      Rails.logger.error("Template content: #{template_content}")
      raise e
    rescue StandardError => e
      Rails.logger.error("Error processing ERB template: #{erb_file}")
      Rails.logger.error("Error message: #{e.message}")
      Rails.logger.error("Backtrace: #{e.backtrace.join("\n")}")
      raise e
    end
  end

  # Samples, reactions and analyses carry a concept DOI that spans their
  # versions; collections (embargo bundles) are not versioned and have none.
  # Neither has a publication made before versioning was turned on, until
  # publications:init_concept gives it one: it is published without a concept
  # rather than failing on it.
  def concept_versioned?
    ENV['REPO_VERSIONING'] == 'true' && concept.present?
  end

  # A scheme-only publication is never registered, so it keeps no DataCite record: the stored
  # one would name its reserved DOI, and oai_metadata_xml is what the OAI-PMH feed serves.
  def stored_metadata_xml(for_concept: false)
    datacite_metadata_xml(for_concept: for_concept) unless scheme_only
  end

  def persit_datacite_metadata_xml!
    mt = stored_metadata_xml
    self.update!(metadata_xml: mt, oai_metadata_xml: mt)
    concept.update!(metadata_xml: stored_metadata_xml(for_concept: true)) if concept_versioned?
    store_json_ld! if state == STATE_COMPLETED
    mt
  end

  def persit_oai_metadata_xml!
    mt = stored_metadata_xml
    self.update_columns(oai_metadata_xml: mt)
    mt
  end

  def transition_from_start_to_metadata_uploading!
    return unless valid_transition(STATE_DC_METADATA_UPLOADING)
    mt = stored_metadata_xml
    self.update!(metadata_xml: mt, oai_metadata_xml: mt, state: STATE_DC_METADATA_UPLOADING)
    concept.update!(metadata_xml: stored_metadata_xml(for_concept: true)) if concept_versioned?
  end

  # Net::HTTPResponse#inspect shows only the status line, so a DataCite 422 used
  # to reach Sentry with no hint of which field the schema rejected. The reason
  # is in the body.
  def datacite_response_info(resp)
    body = resp.body.to_s.strip
    return resp.inspect if body.empty?

    "#{resp.inspect} body: #{body.truncate(1000)}"
  rescue StandardError
    resp.inspect
  end

  def transition_from_metadata_uploading_to_uploaded!
    return unless valid_transition(STATE_DC_METADATA_UPLOADED)

    mds = Repo::Datacite::Mds.new

    # register the doi
    if datacite_enabled?
      resp = mds.upload_metadata(metadata_xml)
      success = resp.is_a?(Net::HTTPSuccess)
      message = "#{datacite_response_info(resp)}: metadata upload#{"ing fail" if !success}ed"
    else
      success = true
      message = "metadata not uploaded in mode #{ENV['PUBLISH_MODE']}"
    end
    logger([message, metadata])
    raise "#{message}" unless success

    if concept_versioned?
      # register the concept doi
      if datacite_enabled?
        resp = mds.upload_metadata(concept.metadata_xml)
        success = resp.is_a?(Net::HTTPSuccess)
        message = "#{datacite_response_info(resp)}: concept metadata upload#{"ing fail" if !success}ed"
      else
        success = true
        message = "concept metadata not uploaded in mode #{ENV['PUBLISH_MODE']}"
      end
      logger([message, metadata])
      raise "#{message}" unless success
    end

    self.update!(state: STATE_DC_METADATA_UPLOADED)
  end

  def transition_from_metadata_uploaded_to_doi_registering!
    return unless valid_transition(STATE_DC_DOI_REGISTERING)
    self.update!(state: STATE_DC_DOI_REGISTERING)
  end

  # DataCite is only called in test mode or production, and never for a
  # scheme-only reaction, which is not registered at all.
  def datacite_enabled?
    (ENV['DATACITE_MODE'] == 'test' || ENV['PUBLISH_MODE'] == 'production') && scheme_only == false
  end

  # A minted DOI is DataCite's to keep: the flag is what #doi_registered?, the DOI
  # resync and publications:mint_concept_dois go by.
  def mark_minted(minted_doi)
    minted_doi.update!(minted: true, minted_at: Time.current)
  end

  def transition_from_doi_registering_to_registered!
    return unless valid_transition(STATE_DC_DOI_REGISTERED)
    mds = Repo::Datacite::Mds.new

    # mint the doi
    suffix = doi.suffix
    short_doi = "#{mds.doi_prefix}/#{suffix}"
    url = "https://#{mds.doi_domain}/inchikey/#{suffix}"
    if datacite_enabled?
      resp = mds.mint(short_doi, url)
      success = resp.is_a?(Net::HTTPSuccess)
      message = "#{datacite_response_info(resp)}: DOI mint#{'ing fail' unless success}ed"
    else
      success = true
      message = "DOI not minted in mode #{ENV['PUBLISH_MODE']}"
    end
    logger([message, "doi: #{short_doi}", "url: #{url}"])
    raise "#{message}:\n #{short_doi} <-> #{url}" unless success

    mark_minted(doi) if datacite_enabled?

    if concept_versioned?
      # mint the concept doi
      concept_suffix = concept.doi.suffix
      concept_short_doi = "#{mds.doi_prefix}/#{concept_suffix}"
      concept_url = "https://#{mds.doi_domain}/inchikey/#{concept_suffix}"
      if datacite_enabled?
        resp = mds.mint(concept_short_doi, concept_url)
        success = resp.is_a?(Net::HTTPSuccess)
        message = "#{datacite_response_info(resp)}: concept DOI mint#{'ing fail' unless success}ed"
      else
        success = true
        message = "concept DOI not minted in mode #{ENV['PUBLISH_MODE']}"
      end
      logger([message, "doi: #{concept_short_doi}", "url: #{concept_url}"])
      raise "#{message}:\n #{concept_short_doi} <-> #{concept_url}" unless success

      mark_minted(concept.doi) if datacite_enabled?
    end


    doi_date = DateTime.now
    # A scheme-only publication is not registered, so its reserved DOI is not recorded as its DOI.
    doi_entry = scheme_only ? {} : { doi: short_doi }
    case element_type
    when 'Sample'
      chem_first = element.pubchem_cid.blank?
      tag_data = {
        doi_reg_at: doi_date,
        sample_version: doi.molecule_count,
      }.merge(doi_entry)
      tag_data[:chem_first] = doi_date if chem_first
      element.update_publication_tag(tag_data)
    when 'Container'
      et = ElementTag.find_or_create_by(
        taggable_type: 'Container', taggable_id: element_id
      )
      tag_data = parent.element.publication_tag.merge({
                                                        published_at: doi_date,
                                                        dataset_version: doi.analysis_count,
                                                      }).merge(scheme_only ? {} : { analysis_doi: short_doi })
      et.update!(
        taggable_data: (et.taggable_data || {}).merge(publication: tag_data)
      )
    when 'Reaction'
      tag_data = {
        doi_reg_at: doi_date,
        reaction_version: doi.molecule_count,
      }.merge(doi_entry)
      element.update_publication_tag(tag_data)
    when 'Collection'
      tag_data = {
        doi_reg_at: doi_date,
        doi: short_doi
      }
    end

    pd = taggable_data.merge(tag_data)
    self.update!(state: STATE_DC_DOI_REGISTERED,taggable_data: taggable_data.merge(pd))
    concept.update_tag if concept_versioned?
    refresh_previous_version_metadata if concept_versioned?
  end

  # Regenerates the stored DataCite metadata and, where DataCite is called, uploads it first, so
  # what is stored keeps matching what DataCite holds. Returns the new record, or nil when it did
  # not change.
  def refresh_registered_metadata!
    xml = stored_metadata_xml
    return if xml == metadata_xml

    if datacite_enabled?
      resp = Repo::Datacite::Mds.new.upload_metadata(xml)
      raise "DataCite metadata upload failed: #{datacite_response_info(resp)}" unless resp.is_a?(Net::HTTPSuccess)
    end
    update_columns(metadata_xml: xml, oai_metadata_xml: xml) # rubocop:disable Rails/SkipsModelValidations
    store_json_ld!
    xml
  end

  # The published publication of the version this one replaces. Only samples and reactions record
  # their successor (tag 'new_version'), so only theirs can point forward to it.
  def previous_version_publication
    return unless %w[Sample Reaction].include?(element_type)

    data = element&.tag&.taggable_data || {}
    previous_id = data.dig('previous_version', 'id')
    previous_id && Publication.find_by(element_type: element_type, element_id: previous_id, state: STATE_COMPLETED)
  end

  # Once this version's DOI exists, the previous version's record can say it was succeeded
  # (IsPreviousVersionOf). A failure here must not hold up this publication; it is logged, and
  # publications:refresh_version_metadata catches it up.
  def refresh_previous_version_metadata
    previous_version_publication&.refresh_registered_metadata!
  rescue StandardError => e
    logger(["previous version metadata not refreshed: #{e.message}"])
  end

  def transition_from_doi_registered_to_pubchem_registering!
    return unless valid_transition(STATE_PUBCHEM_REGISTERING)
    self.update!(state: STATE_PUBCHEM_REGISTERING)
  end

  def transition_from_doi_pubchem_registering_to_registered!
    return unless valid_transition(STATE_PUBCHEM_REGISTERED)
    if element_type == 'Sample'
      metadata_obj = OpenStruct.new(sample: element)
      metadata_file = ERB.new(File.read(
        File.join(Rails.root,'app', 'publish', 'pubchem_metadata.sdf.erb')
                              ))
      mt = metadata_file.result(metadata_obj.instance_eval { binding })
      if (production = Rails.env.production? && ENV['PUBLISH_MODE'] == 'production') && scheme_only == false
        ftp = Net::FTP.new('ftp-private.ncbi.nlm.nih.gov')
        ftp.passive = true
        ftp.login(ENV['PUBCHEM_LOGIN'], ENV['PUBCHEM_PASSWORD'])
        ftp.puttextcontent(mt, doi.suffix + '.sdf.in')
        ftp.close
      end
      message = "\n---MOLFILE START---"
      element.update_publication_tag(pubchem_reg_at: DateTime.now)
      pd = taggable_data.merge(pubchem_reg_at: DateTime.now)
      logger([message, mt, "Pubchem FTP upload #{production ? '' : 'NOT'} sent (mode: #{ENV['PUBLISH_MODE']})"])
    end
    self.update!(state: STATE_PUBCHEM_REGISTERED, taggable_data: taggable_data.merge(pd))
    concept.update_tag if concept_versioned?
  end

  def transition_from_pubchem_registered_to_completing!
    return unless valid_transition(STATE_COMPLETING)
    self.update!(state: STATE_COMPLETING)
  end

  def transition_from_doi_registered_to_completing!
    return unless valid_transition(STATE_COMPLETING)
    self.update!(state: STATE_COMPLETING)
  end

  def transition_from_completing_to_completed!
    return unless valid_transition(STATE_COMPLETED)
    pd = {}
    time = DateTime.now
    if element_type != 'Container' && element_type != 'Collection'
      creator_ids = taggable_data['author_ids']
      su_id = User.chemotion_user.id

      pending_collection_ids = Collection.joins(
        "INNER JOIN sync_collections_users ON sync_collections_users.collection_id = collections.id"
      ).where("sync_collections_users.shared_by_id = ?", su_id)
       .where("sync_collections_users.user_id in (?)", published_by)
                                         .where("collections.label = 'Pending Publications'").pluck(:id)

      my_published_collection_ids = Collection.joins(
        "INNER JOIN sync_collections_users ON sync_collections_users.collection_id = collections.id"
      ).where("sync_collections_users.shared_by_id = ?", User.chemotion_user.id)
       .where("sync_collections_users.user_id in (?)", [published_by] + creator_ids)
                                              .where("collections.label = 'Published Elements'")
                                              .pluck(:id)

      # A scheme-only reaction and the products published with it stay out of the
      # public collection, so its samples never show up next to the registered ones.
      if scheme_only
        published_collection_ids = my_published_collection_ids + [Collection.scheme_only_reactions_collection.id]
                                 else
        published_collection_ids = my_published_collection_ids + [Collection.public_collection_id]
                                 end
      collections_klass = "Collections#{element_type}".constantize
      if element_type == 'Sample'
        gl_col_ids = collections_klass.joins(:collection).where(sample_id: element_id).where("collections.label = 'Group Lead Review'").pluck :collection_id
      end
      if element_type == 'Reaction'
        gl_col_ids = collections_klass.joins(:collection).where(reaction_id: element_id).where("collections.label = 'Group Lead Review'").pluck :collection_id
      end
      collections_klass.remove_in_collection([element_id], gl_col_ids) if gl_col_ids.present?
      collections_klass.remove_in_collection([element_id], pending_collection_ids)
      collections_klass.remove_in_collection([element_id], Collection.element_to_review_collection.pluck(:id))
      collections_klass.remove_in_collection([element_id], [Collection.embargo_accepted_collection&.id])
      collections_klass.create_in_collection([element_id], published_collection_ids)

      element.update_publication_tag(published_at: time)
      pd = taggable_data.merge(published_at: time)
      logger(['moved to collections'])
    end
    self.update!(state: STATE_COMPLETED, published_at: time)

    # Generate publication zip file and update taggable_data
    generate_publication_zip!(pd)

    # Generate Chemotion zip file for element export
    chemotion_zip_path = generate_chemotion_zip
    if chemotion_zip_path
      pd[:chemotion_zip_path] = chemotion_zip_path
      # Generate download URL from file path
      # Handle both absolute and relative paths
      relative_path = if chemotion_zip_path.start_with?('/')
                        # Absolute path: convert to relative from public directory
                        Pathname.new(chemotion_zip_path).relative_path_from(Rails.public_path).to_s
                      else
                        # Already relative path: use as-is
                        chemotion_zip_path
                      end
      download_url = "#{ENV['PUBLIC_URL']}/#{relative_path}"
      pd[:chemotion_zip_url] = download_url
    end

    self.update!(taggable_data: taggable_data.merge(pd))
    concept.update_tag if concept_versioned?
    trigger_nmrxiv_upload
  end

  def default_line
    @default_line ||= "#{element_type} #{element_id}: "
  end

  def valid_transition(to_state)
    case to_state
    when STATE_START
      valid = [STATE_START].include?(state)

    when STATE_ACCEPTED
      valid = [STATE_ACCEPTED].include?(state)

    # Re-entrant on purpose. A failed embargo run leaves its whole batch sitting here, and
    # transition_from_start_to_metadata_uploading! is the step that regenerates metadata_xml.
    # Without this, the retry skips regeneration and re-uploads the very document DataCite just
    # rejected, so a deployed fix never reaches the batch that needs it. Repeating the step is
    # safe: it only rewrites the XML columns, and nothing external has happened yet -- no
    # metadata accepted by DataCite, no DOI minted.
    when STATE_DC_METADATA_UPLOADING
      valid = [STATE_ACCEPTED, STATE_DC_METADATA_UPLOADING].include?(state)

    when STATE_DC_METADATA_UPLOADED
      valid = [STATE_DC_METADATA_UPLOADING].include?(state)

    when STATE_DC_DOI_REGISTERING
      valid = [STATE_DC_METADATA_UPLOADED].include?(state)

    when STATE_DC_DOI_REGISTERED
      valid = [STATE_DC_DOI_REGISTERING].include?(state)

    when STATE_PUBCHEM_REGISTERING
      valid = (element_type == 'Sample') && [STATE_DC_DOI_REGISTERED].include?(state)

    when STATE_PUBCHEM_REGISTERED
      valid = [STATE_PUBCHEM_REGISTERING].include?(state)

    when STATE_COMPLETING
      valid = if element_type == 'Sample'
                [STATE_PUBCHEM_REGISTERED].include?(state)
              else
                [STATE_DC_DOI_REGISTERED, STATE_COMPLETING].include?(state)
              end

    when STATE_COMPLETED
      valid = [STATE_COMPLETING].include?(state)
    end

    log_invalid_transition(to_state) unless valid
    valid
  end

  def literals_sql(e_id, e_type)
    <<~SQL
      select l.*,
      case l.litype
      when 'citedOwn' then 'IsCitedBy'
      when 'citedRef' then 'Continues'
      when 'referTo' then 'References'
      end relationtype,
      case
      when nullif(l2.doi,'') is not null then 'DOI' || ' {|} ' || 'https://dx.doi.org/' || doi
      when nullif(l2.isbn,'') is not null then 'ISBN' || ' {|} ' || isbn
      when nullif(l2.url,'') is not null then 'URL' || ' {|} ' || url
      end relatedIdentifiertype,
      l2.title, l2.url, l2.refs, l2.doi, l2.isbn
      from literals l
      join literatures l2 on l.literature_id = l2.id
      where l.element_id = #{e_id} and l.element_type = '#{e_type}' and l.litype in ('citedOwn', 'citedRef', 'referTo')
      order by l.id
    SQL
  end

  def get_xvial(xvial)
    com_config = Rails.configuration.compound_opendata
    return nil unless com_config.present? && xvial.present?

    CompoundOpenData.safe_fetch do
      CompoundOpenData.where("x_data ->> 'xid' = ?", xvial).to_a
    end
  end

  def cust_sample
    if element_type == 'Sample'
      desc_type = "#{element.decoupled ? 'de' : ''}coupled_sample#{element.molecule_inchikey == 'DECOUPLED' ? '' : '_structure'}"
      melting_point = range_to_s(element.melting_point)
      boiling_point = range_to_s(element.boiling_point)

      { type: desc_type, melting_point: melting_point, boiling_point: boiling_point, x_id: get_xvial(element.tag&.taggable_data&.dig('xvial','num'))&.first&.x_short_label  }
    else
      {}
    end
  end

  def range_to_s(val)
    if val.begin == -Float::INFINITY && val.end == Float::INFINITY
      ''
    else
      start = val.begin == -Float::INFINITY ? '' : val.begin.to_f
      finish = val.end == Float::INFINITY ? '' : val.end.to_f
      "#{start}#{start == '' || finish == '' ? '' : ' - '}#{finish} (°C)"
    end
  end

  def log_invalid_transition(to_state)
    logger("CANNOT TRANSITION from #{state} to #{to_state}")
  end

  # Get the zip file path stored in taggable_data
  # Works for Sample, Reaction, and Collection publications
  def zip_file_path
    path = taggable_data&.dig('zip_file_path')
    return nil unless path
    # Maintain backward compatibility: if path is absolute (starts with /), return it as is.
    # Otherwise, join it with Rails.public_path.
    path.start_with?('/') ? path : Rails.public_path.join(path).to_s
  end

  # Get the zip download URL stored in taggable_data
  # Works for Sample, Reaction, and Collection publications
  def zip_download_url
    taggable_data&.dig('zip_download_url')
  end

  # Get the Chemotion zip file path stored in taggable_data
  def chemotion_zip_path
    path = taggable_data&.dig('chemotion_zip_path')
    return nil unless path
    # Maintain backward compatibility: if path is absolute (starts with /), return it as is.
    # Otherwise, join it with Rails.public_path.
    path.start_with?('/') ? path : Rails.public_path.join(path).to_s
  end

  # Get the Chemotion zip download URL stored in taggable_data
  def chemotion_zip_url
    taggable_data&.dig('chemotion_zip_url')
  end

  # Check if zip file exists at the stored path
  def zip_file_exists?
    path = zip_file_path
    return false unless path
    File.exist?(path)
  end

  # Check if chemotion zip file exists at the stored path
  def chemotion_zip_exists?
    path = chemotion_zip_path
    return false unless path
    File.exist?(path)
  end

  # Get information about bundled zip files for Collection publications
  # Returns an array of hashes with sample/reaction IDs and their zip paths
  # def bundled_zip_files
  #   return [] unless element_type == 'Collection'

  #   collection = element
  #   return [] unless collection

  #   bundled_files = []

  #   # Get sample zip files
  #   if collection.respond_to?(:samples)
  #     collection.samples.each do |sample|
  #       sample_pub = Publication.find_by(element_type: 'Sample', element_id: sample.id, state: 'completed', ancestry: nil)
  #       if sample_pub && sample_pub.zip_file_path && File.exist?(sample_pub.zip_file_path)
  #         bundled_files << {
  #           type: 'Sample',
  #           id: sample.id,
  #           zip_path: sample_pub.zip_file_path,
  #           download_url: sample_pub.zip_download_url
  #         }
  #       end
  #     end
  #   end

  #   # Get reaction zip files
  #   if collection.respond_to?(:reactions)
  #     collection.reactions.each do |reaction|
  #       reaction_pub = Publication.find_by(element_type: 'Reaction', element_id: reaction.id, state: 'completed', ancestry: nil')
  #       if reaction_pub && reaction_pub.zip_file_path && File.exist?(reaction_pub.zip_file_path)
  #         bundled_files << {
  #           type: 'Reaction',
  #           id: reaction.id,
  #           zip_path: reaction_pub.zip_file_path,
  #           download_url: reaction_pub.zip_download_url
  #         }
  #       end
  #     end
  #   end

  #   bundled_files
  # end

  # Generate publication zip file and update the provided data hash
  # @param data_hash [Hash] the hash to update with zip file information
  def generate_publication_zip!(data_hash)
    return unless %w[Sample Reaction Collection].include?(element_type)

    begin
      zip_service = PublicationZipService.new(self)
      result = zip_service.generate_zip

      if result[:success]
        # Store the zip file path in the provided data hash
        data_hash[:zip_file_path] = result[:file_path]
        data_hash[:zip_download_url] = result[:download_url]
        logger(["Publication zip generated successfully", "Path: #{result[:file_path]}"])
      else
        logger(["Failed to generate publication zip", "Error: #{result[:error]}"])
      end
    rescue => e
      logger(["Error generating publication zip", "Exception: #{e.message}"])
      logger(["Backtrace: #{e.backtrace.join("\n")}"])
    end
  end

  # Generate element zip file using ExportElement for Sample/Reaction or ExportCollections for Collection
  # @param export_id [String] unique identifier for the export (optional, defaults to generated value)
  # @param format [String] export format (default: 'zip')
  # @return [String, nil] path to the generated zip file or nil if invalid
  def generate_chemotion_zip(export_id: nil, format: 'zip')
    return unless %w[Sample Reaction Collection].include?(element_type)

    begin
      # Generate export_id if not provided
      export_id ||= "pub_#{id}_#{element_type.downcase}_#{element_id}_#{Time.now.to_i}"

      # Generate export metadata
      export_metadata = generate_export_metadata

      # Use appropriate export class based on element type
      temp_file_path = if element_type == 'Collection'
                         # Use ExportCollections for collections
                         exporter = Export::ExportCollections.new(export_id, [element_id], format, false, false)
                         exporter.export_metadata = export_metadata
                         exporter.prepare_data
                         exporter.to_file
                       else
                         # Use ExportElement for samples and reactions
                         Export::ExportElement.generate(
                           export_id,
                           element_type,
                           element_id,
                           format,
                           export_metadata
                         )
                       end

      return nil unless temp_file_path && File.exist?(temp_file_path)

      # Generate organized file path with year/month structure
      organized_path = generate_chemotion_file_path
      return nil unless organized_path

      # Ensure directory structure exists
      directory = File.dirname(organized_path)
      FileUtils.mkdir_p(directory) unless Dir.exist?(directory)

      # Move file to organized location
      FileUtils.mv(temp_file_path, organized_path)

      logger(["Element zip generated successfully", "Path: #{organized_path}", "Export ID: #{export_id}"])
      # Return relative path from public directory for storage
      Pathname.new(organized_path).relative_path_from(Rails.public_path).to_s
    rescue => e
      logger(["Error generating element zip", "Exception: #{e.message}"])
      logger(["Backtrace: #{e.backtrace.join("\n")}"])
      nil
    end
  end

  # Generate organized file path for Chemotion zip with year/month structure
  # @return [String, nil] the organized file path or nil on error
  def generate_chemotion_file_path
    begin
      # Get published_at date, fallback to current date if not available
      date = published_at || Time.current
      year = date.year
      month = date.month

      # Determine base directory based on element type
      base_directory = case element_type&.downcase
                       when 'sample'
                         Rails.public_path.join('zip/samples')
                       when 'reaction'
                         Rails.public_path.join('zip/reactions')
                       when 'collection'
                         Rails.public_path.join('zip/collections')
                       else
                         Rails.public_path.join('zip/others')
                       end

      # Generate filename: chemotion_xxx.zip where xxx is the publication ID
      filename = "chemotion_#{element_type}_#{id}.zip"

      # Construct full path: public/zip/[samples|reactions|collections]/year/month/chemotion_xxx.zip
      file_path = base_directory.join(year.to_s, month.to_s, filename)

      file_path.to_s
    rescue StandardError => e
      logger(["Failed to generate chemotion file path", "Error: #{e.message}"])
      nil
    end
  end

  # Generate metadata hash for export
  # @return [Hash] metadata information for the export
  def generate_export_metadata
    # Read version information from VERSION file
    version_data = read_version_file

    {
      export_datetime: Time.current.iso8601,
      repository: {
        name: 'Chemotion Repository',
        url: ENV['PUBLIC_URL'],
        mode: ENV['PUBLISH_MODE'],
        version: version_data
      }
    }
  end

  # Read version information from VERSION file
  # @return [Hash] version information
  def read_version_file
    version_file_path = Rails.root.join('VERSION')
    return {} unless File.exist?(version_file_path)

    begin
      version_content = File.read(version_file_path)
      version_hash = {}

      version_content.each_line do |line|
        line = line.strip
        next if line.empty?

        key, value = line.split(':', 2)
        version_hash[key.strip] = value&.strip if key && value
      end

      version_hash
    rescue StandardError => e
      logger(["Error reading VERSION file", "Exception: #{e.message}"])
      {}
    end
  end

  def self.repo_log_exception(exception, options = {})
    Publication.repository_logger.error(self.class.name);
    Publication.repository_logger.error("options [#{options}] \n ")
    Publication.repository_logger.error("exception: #{exception.message} \n")
    Publication.repository_logger.error(exception.backtrace.join("\n"))

    # send message to admin
    Message.create_msg_notification(
      channel_id: Channel.find_by(subject: Channel::SUBMITTING)&.id,
      message_from: User.find_by(name_abbreviation: 'CHI')&.id,
      autoDismiss: 5,
      message_content: { 'data': "Repository Error Log: #{exception.message}" },
    )
  end

  def logger(message_arr)
    message = [message_arr].flatten.join("\n")
    publication_logger.info(
      <<~INFO
      ******** MODE #{ENV['PUBLISH_MODE']}********
        Publication #{id}. STATE: #{state}: #{default_line}
        #{message}
        ********************************************************************************
      INFO
    )
  end

  private

  # Check if the state just changed to completed
  def state_changed_to_completed?
    saved_change_to_state? && state == STATE_COMPLETED
  end

  # Trigger nmrXiv upload job asynchronously
  def trigger_nmrxiv_upload
    return unless ancestry.present? && ancestry == '/'
    # A scheme-only reaction publishes its scheme; its data stays in the repository.
    return if scheme_only
    return unless ExternalServicesConfig.nmrxiv_enabled?
    return unless element_type == 'Reaction' || element_type == 'Sample'

    delay(run_at: 1.second.from_now).call_nmrxiv_service
  rescue => e
    logger("Error queuing nmrXiv auto-upload job: #{e.message}")
  end

  def call_nmrxiv_service
    NmrxivAutoUploadService.new(id).call
  rescue => e
    logger("Error call_nmrxiv_service: #{e.message}")
  end
end
