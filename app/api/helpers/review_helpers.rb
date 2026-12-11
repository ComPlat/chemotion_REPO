# frozen_string_literal: true

# A helper for reviewing publications
# It includes the following methods:
# 1. get_review_list: Get the list of publications to review
# 2. fetch_reviewing_reaction: Fetch the details of a reaction for reviewing
# 3. fetch_reviewing_sample: Fetch the details of a sample for reviewing

module ReviewHelpers
  extend Grape::API::Helpers
  include CompoundHelpers

  # A submission's references are 'detail' while it is under review and 'public' once accepted
  # (ReviewProcess#public_literature), so the review page reads both.
  REVIEW_LITERAL_CATEGORIES = %w[detail public].freeze

  def get_review_list(params, current_user, is_reviewer = false)
    type = params[:type].blank? || params[:type] == 'All' ? %w[Sample Reaction] : params[:type].chop!
    state = params[:state].empty? || params[:state] == 'All' ? [Publication::STATE_PENDING, Publication::STATE_REVIEWED, Publication::STATE_ACCEPTED] : params[:state]
    pub_scope = Publication.where(state: state, ancestry: '/', element_type: type)
    pub_scope = pub_scope.where("published_by = ? OR (review -> 'reviewers')::jsonb @> '?' OR (review -> 'submitters')::jsonb @> '?'", current_user.id, current_user.id, current_user.id) unless is_reviewer
    unless params[:search_value].blank? || params[:search_value] == 'All'
      case params[:search_type]
      when 'Submitter'
        pub_scope = pub_scope.where(published_by: params[:search_value])
      when 'Embargo'
        embargo_search = <<~SQL
          (element_type = 'Reaction' and element_id in (select reaction_id from collections_reactions cr where cr.deleted_at is null and cr.collection_id = ?))
          or
          (element_type = 'Sample' and element_id in (select sample_id from collections_samples cs where cs.deleted_at is null and cs.collection_id = ?))
        SQL
        embargo_search = ActiveRecord::Base.send(:sanitize_sql_array, [embargo_search, params[:search_value], params[:search_value]])
        pub_scope = pub_scope.where(embargo_search)
      when 'Name'
        r_name_sql = " r.short_label like '%#{ActiveRecord::Base.send(:sanitize_sql_like, params[:search_value])}%' "
        s_name_sql = " s.short_label like '%#{ActiveRecord::Base.send(:sanitize_sql_like, params[:search_value])}%' "
        name_search = <<~SQL
          (element_type = 'Reaction' and element_id in (select id from reactions r where #{r_name_sql}))
          or
          (element_type = 'Sample' and element_id in (select id from samples s where #{s_name_sql}))
        SQL
        pub_scope = pub_scope.where(name_search)
      end
    end
    pub_scope = pub_scope.where("taggable_data->'user_labels' @> '?'", params[:label]) if params[:label].present?
    list = pub_scope.order('publications.updated_at desc')
    elements = []
    paginate(list).each do |e|
      element_type = e.element&.class&.name
      next if element_type.nil?

      u = User.with_deleted.find(e.published_by) unless e.published_by.nil?
      svg_file = e.element.reaction_svg_file if element_type == 'Reaction'
      title = e.element.short_label if element_type == 'Reaction'

      svg_file = e.element.sample_svg_file if element_type == 'Sample'
      title = e.element.short_label if element_type == 'Sample'
      review_info = Repo::FetchHandler.repo_review_info(e, current_user&.id)
      checklist = e.review && e.review['checklist'] if is_reviewer || review_info[:groupleader] == true
      scheme_only = element_type == 'Reaction' && e.taggable_data && e.taggable_data['scheme_only']

      label_ids = (e.taggable_data && e.taggable_data['user_labels']) || []
      labels = UserLabel.public_labels(label_ids, current_user, e.state == Publication::STATE_COMPLETED) unless label_ids.nil?
      elements.push(
        id: e.element_id, svg: svg_file, type: element_type, title: title, checklist: checklist || {}, review_info: review_info, isReviewer: is_reviewer,
        published_by: u&.name, submitter_id: u&.id, submit_at: e.created_at, state: e.state, embargo: Repo::FetchHandler.find_embargo_collection(e).label, scheme_only: scheme_only, labels: labels
      )
    end
    { elements: elements }
  rescue StandardError => e
    Publication.repo_log_exception(e, { params: params, user_id: current_user&.id, is_reviewer: is_reviewer })
    { error: e.message }
  end

  # As in PublicHelpers, only reviewers see the actual X-Vial number.
  def review_xvial_num(tag_data, current_user)
    num = tag_data.dig('xvial', 'num')
    return num if num.blank?

    User.reviewer_ids.include?(current_user&.id) ? num : 'x'
  end

  # The Compound-Platform (X-Vial) payload the review pages need: the stored
  # X-Vial number of the sample plus the reference list the edit modal shows.
  # Without it the review page renders an empty modal while the published
  # page, which builds the same data in PublicHelpers, shows the record.
  def review_xvial_data(sample, current_user)
    tag_data = sample.tag&.taggable_data || {}
    xvial = review_xvial_num(tag_data, current_user)
    xvial_com = build_xvial_com(sample.molecule&.inchikey, current_user&.id)
    xvial_com[:hasSample] = xvial.present?

    { xvial: xvial, comp_num: tag_data.dig('xvial', 'comp_num'), xvial_com: xvial_com }
  end

  def fetch_reviewing_reaction(reaction, publication, current_user)
    reaction = Reaction.where(id: params[:id])
    .select(
      <<~SQL
        reactions.id, reactions.name, reactions.description, reactions.reaction_svg_file, reactions.short_label,
        reactions.status, reactions.tlc_description, reactions.tlc_solvents, reactions.rf_value,
        reactions.temperature, reactions.timestamp_start,reactions.timestamp_stop,reactions.observation,
        reactions.rinchi_string, reactions.rinchi_long_key, reactions.rinchi_short_key,reactions.rinchi_web_key,
        (select json_extract_path(taggable_data::json, 'publication') from publications where element_type = 'Reaction' and element_id = reactions.id) as publication,
        reactions.duration
      SQL
    ).includes(container: :attachments).last
    literatures = Repo::FetchHandler.literatures_by_cat(reaction.id, 'Reaction', REVIEW_LITERAL_CATEGORIES) || []
    reaction.products.each do |p|
    literatures += Repo::FetchHandler.literatures_by_cat(p.id, 'Sample', REVIEW_LITERAL_CATEGORIES)
    end
    schemeList = Repo::FetchHandler.get_reaction_table(reaction.id)
    review_info = Repo::FetchHandler.repo_review_info(publication, current_user&.id)
    pub_info = Repo::FetchHandler.get_pub_info(publication)
    history_only = !(User.reviewer_ids.include?(current_user.id) || review_info[:groupleader] == true)
    publication.review&.slice!('history') if history_only
    published_user = User.with_deleted.find(publication.published_by) unless publication.nil?
    # the entity serializes the reaction's own publication, not the one sliced above
    entities = Entities::RepoReactionEntity.represent(reaction, serializable: true, current_user: current_user,
                                                                review_history_only: history_only)
    entities[:literatures] = literatures unless entities.nil? || literatures.blank?
    entities[:isReviewer] = current_user.present? && User.reviewer_ids.include?(current_user.id) ? true : false
    entities[:schemes] = schemeList unless entities.nil? || schemeList.blank?
    entities[:segments] = Labimotion::SegmentEntity.represent(reaction.segments)

    infos = {}
    ana_infos = {}
    pd_infos = {}

    publication.state != Publication::STATE_COMPLETED && publication.descendants.each do |pp|
      review = pp.review || {}
      info = review['info'] || {}
      next if info.empty?
      if pp.element_type == 'Sample'
        pd_infos[pp.element_id] = info['comment']
      else
        ana_infos[pp.element_id] = info['comment']
      end
    end
    entities[:infos] = { pub_info: pub_info, pd_infos: pd_infos, ana_infos: ana_infos }

    entities[:products].each do |p|
      product_publication = Publication.find_by(element_type: 'Sample', element_id: p[:id])
      p[:pub_info] = Repo::FetchHandler.get_pub_info(product_publication)
      p[:ana_infos] = Repo::FetchHandler.get_ana_info(product_publication)
      product = reaction.products.find { |s| s.id == p[:id] }
      next if product.nil?

      p[:components] = Repo::MixtureComponents.serialize(product)
      xvial_data = review_xvial_data(product, current_user)
      p[:xvialCom] = xvial_data[:xvial_com]
      # the entity's tag is where the product header reads the number from
      product_xvial = p.dig(:tag, :taggable_data, 'xvial')
      product_xvial['num'] = xvial_data[:xvial] if product_xvial.is_a?(Hash)
    end

    embargo = Repo::FetchHandler.find_embargo_collection(publication)
    entities[:embargo] = embargo&.label
    entities[:embargoId] = embargo&.id
    label_ids = publication.taggable_data['user_labels'] || [] unless publication.taggable_data.nil?
    user_labels = UserLabel.public_labels(label_ids, current_user, publication.state == Publication::STATE_COMPLETED) unless label_ids.nil?
    entities[:labels] = user_labels
    embargo_fundings = Repo::FetchHandler.transform_funding_references(embargo) if embargo.present?
    fundings = Repo::FetchHandler.transform_funding_references(reaction)
    fundings = embargo_fundings + fundings if embargo_fundings.present?
    entities[:fundingReferences] = fundings if fundings.present?
    {
    reaction: entities,
    selectEmbargo: Publication.find_by(element_type: 'Collection', element_id: embargo&.id)&.seen_by(current_user),
    pub_name: published_user&.name || '',
    review_info: review_info
    }
  rescue StandardError => e
    Publication.repo_log_exception(e, { reaction: reaction&.id, publication: publication&.id, current_user: current_user&.id })
    { error: e.message }
  end

  def fetch_reviewing_sample(sample, publication, current_user)
    review_sample = { **sample.serializable_hash.deep_symbolize_keys }
    review_sample[:isReviewer] = current_user.present? && User.reviewer_ids.include?(current_user.id) ? true : false
    review_sample[:segments] = sample.segments.present? ? Labimotion::SegmentEntity.represent(sample.segments) : []
    review_sample[:pub_info] = Repo::FetchHandler.get_pub_info(publication)
    review_sample[:ana_infos] = Repo::FetchHandler.get_ana_info(publication)
    containers = Entities::ContainerEntity.represent(sample.container)
    # publication = Publication.find_by(element_id: params[:id], element_type: 'Sample')
    review_info = review_info = Repo::FetchHandler.repo_review_info(publication, current_user&.id)
    # preapproved = publication.review.dig('checklist', 'glr', 'status') == true
    # is_leader = publication.review.dig('reviewers')&.include?(current_user&.id)
    publication.review&.slice!('history') unless User.reviewer_ids.include?(current_user.id) || review_info[:groupleader] == true
    published_user = User.with_deleted.find(publication.published_by) unless publication.nil?
    literatures = Repo::FetchHandler.literatures_by_cat(params[:id], 'Sample', REVIEW_LITERAL_CATEGORIES)
    # embargo = PublicationCollections.where("(elobj ->> 'element_type')::text = 'Sample' and (elobj ->> 'element_id')::integer = #{sample.id}")&.first&.label
    embargo = Repo::FetchHandler.find_embargo_collection(publication)
    review_sample[:embargo] = embargo&.label
    review_sample[:embargoId] = embargo&.id
    review_sample[:user_labels] = publication.taggable_data['user_labels'] || [] unless publication.taggable_data.nil?
    review_sample[:showed_name] = sample.showed_name
    review_sample[:components] = Repo::MixtureComponents.serialize(sample)
    label_ids = publication.taggable_data['user_labels'] || [] unless publication.taggable_data.nil?
    user_labels = UserLabel.public_labels(label_ids, current_user, publication.state == Publication::STATE_COMPLETED) unless label_ids.nil?
    embargo_fundings = Repo::FetchHandler.transform_funding_references(embargo) if embargo.present?
    fundings = Repo::FetchHandler.transform_funding_references(sample)
    fundings = embargo_fundings + fundings if embargo_fundings.present?
    review_sample[:fundingReferences] = fundings if fundings.present?
    xvial_data = review_xvial_data(sample, current_user)
    review_sample[:xvial] = xvial_data[:xvial]
    review_sample[:comp_num] = xvial_data[:comp_num]
    {
      molecule: MoleculeGuestSerializer.new(sample.molecule).serializable_hash.deep_symbolize_keys,
      sample: review_sample,
      xvialCom: xvial_data[:xvial_com],
      labels: user_labels,
      publication: publication.seen_by(current_user),
      literatures: literatures,
      analyses: containers,
      selectEmbargo: Publication.find_by(element_type: 'Collection', element_id: embargo&.id)&.seen_by(current_user),
      doi: Entities::DoiEntity.represent(sample.doi, serializable: true),
      pub_name: published_user&.name,
      review_info: review_info,
      isReviewer: current_user.present? && User.reviewer_ids.include?(current_user.id) ? true : false
    }
  rescue StandardError => e
    Publication.repo_log_exception(e, { sample: sample&.id, publication: publication&.id, current_user: current_user&.id })
    { error: e.message }
  end

  def save_repo_authors(declared_params, pub, current_user)
    et = ElementTag.find_or_create_by(taggable_id: declared_params[:elementId], taggable_type: declared_params[:elementType])
    tagg_data = declared_params[:taggData] || {}
    leaders = declared_params[:leaders]
    if tagg_data.present?
      tagg_data['author_ids'] = tagg_data['creators']&.map { |cr| cr['id'] }

      creators_aff_ids = tagg_data['creators']&.map { |cr| cr['affiliationIds'] }&.flatten&.compact || []

      contributors = tagg_data['contributors'] || {}
      contributors_aff_ids = if contributors.is_a?(Array)
                               contributors.map { |c| c['affiliationIds'] }.flatten.compact
                             elsif contributors.is_a?(Hash)
                               contributors['affiliationIds'] || []
                             else
                               []
                             end

      all_aff_ids = (creators_aff_ids + contributors_aff_ids).uniq
      tagg_data['affiliation_ids'] = all_aff_ids
      affiliation_ids_to_keep = all_aff_ids

      # Process affiliations and ensure all have ROR IDs when possible
      if tagg_data['affiliations'].present?
        # Filter affiliations to only include those in affiliation_ids
        tagg_data['affiliations'] = tagg_data['affiliations']&.select { |k, _| affiliation_ids_to_keep.include?(k.to_i) }

        # Initialize or reset rors hash
        tagg_data['rors'] ||= {}
        new_rors = {}

        # Process each affiliation that we're keeping
        tagg_data['affiliations'].each do |id, affiliation_value|
          affiliation_id = id.to_i

          # First try to look up the ROR ID from the Affiliation model
          db_affiliation = Affiliation.find_by(id: affiliation_id)
          if db_affiliation&.ror_id.present?
            new_rors[id] = db_affiliation.ror_id
            next
          end

          # If not found in the database, check if we already have it in the current tagg_data
          if tagg_data['rors'][id].present?
            new_rors[id] = tagg_data['rors'][id]
            next
          end

          # Check if it exists in the publication data
          if pub.taggable_data.present? && pub.taggable_data['rors'].present? && pub.taggable_data['rors'][id.to_s].present?
            new_rors[id] = pub.taggable_data['rors'][id.to_s]
            next
          end

          # If still not found, try to look it up using the helper function
          parts = affiliation_value.to_s.split(', ')
          organization_name = parts.size > 1 ? parts[1] : nil
          country = parts.size > 2 ? parts[2] : nil

          # Skip if we don't have enough information
          next if organization_name.blank?

          # Try to find ROR ID
          ror_result = lookup_ror_data(organization_name, country)
          new_rors[id] = ror_result if ror_result.present?
        end

        # Replace the rors with our filtered and updated version
        tagg_data['rors'] = new_rors
      else
        # If no affiliations provided, ensure we clean up any existing ones that aren't in the kept IDs
        tagg_data['affiliations'] = {}
        tagg_data['rors'] = {}
      end

      pub_taggable_data = pub.taggable_data || {}

      # Clean up any existing affiliations and rors that are not in the kept IDs
      if pub_taggable_data['affiliations'].present?
        pub_taggable_data['affiliations'] = pub_taggable_data['affiliations'].select { |k, _| affiliation_ids_to_keep.include?(k.to_i) }
      end

      if pub_taggable_data['rors'].present?
        pub_taggable_data['rors'] = pub_taggable_data['rors'].select { |k, _| affiliation_ids_to_keep.include?(k.to_i) }
      end

      # Merge the new data
      pub_taggable_data = pub_taggable_data.deep_merge(tagg_data || {})
      pub_taggable_data['contributors'] = tagg_data['contributors'] if tagg_data['contributors'].present?
      pub_taggable_data['creators'] = tagg_data['creators'] if tagg_data['creators'].present?
      pub.update(taggable_data: pub_taggable_data)

      et_taggable_data = et.taggable_data || {}
      pub_tag = et_taggable_data['publication'] || {}

      # Also clean up element tag data
      if pub_tag['affiliations'].present?
        pub_tag['affiliations'] = pub_tag['affiliations'].select { |k, _| affiliation_ids_to_keep.include?(k.to_i) }
      end

      if pub_tag['rors'].present?
        pub_tag['rors'] = pub_tag['rors'].select { |k, _| affiliation_ids_to_keep.include?(k.to_i) }
      end

      pub_tag = pub_tag.deep_merge(tagg_data || {})
      pub_tag['contributors'] = tagg_data['contributors'] if tagg_data['contributors'].present?
      pub_tag['creators'] = tagg_data['creators'] if tagg_data['creators'].present?
      et_taggable_data['publication'] = pub_tag
      et.update(taggable_data: et_taggable_data)
    end

    if !leaders.nil?
      review = pub.review || {}
      orig_leaders = review['reviewers'] || []
      curr_leaders = leaders.map { |l| l['id'] }

      del_leaders = orig_leaders - curr_leaders
      new_leaders = curr_leaders - orig_leaders
      pub.update(review: review.deep_merge({ 'reviewers' => curr_leaders }))
      reassign_leaders(pub, current_user, del_leaders, new_leaders) if del_leaders.present? || new_leaders.present?
    end
    pub
  rescue StandardError => e
    Publication.repo_log_exception(e, { declared_params: declared_params, pub: pub&.id, current_user: current_user&.id })
    { error: e.message }
  end

  def reassign_leaders(pub, current_user, del_leaders, new_leaders)
    pub_user = User.with_deleted.find(pub.published_by)
    element = pub.element
    return false unless pub_user && element

    if new_leaders.present?
      new_leader_list = User.where(id: new_leaders, type: 'Person')
      new_leader_list&.each do |user|
        col = user.find_or_create_grouplead_collection
        case pub.element_type
        when 'Sample'
          CollectionsSample
        when 'Reaction'
          CollectionsReaction
        end.create_in_collection([element.id], [col.id])
      end
    end

    if del_leaders.present?
      del_leader_list = User.where(id: del_leaders, type: 'Person')
      del_leader_list&.each do |user|
        col = user.find_or_create_grouplead_collection
        case pub.element_type
        when 'Sample'
          CollectionsSample
        when 'Reaction'
          CollectionsReaction
        end.remove_in_collection([element.id], [col.id])
      end
    end
  rescue StandardError => e
    Publication.repo_log_exception(e, { pub: pub&.id, current_user: current_user&.id, del_leaders: del_leaders, new_leaders: new_leaders })
    raise e
  end

  def review_advanced_search(params, current_user)
    result = case params[:type]
              when 'Submitter'
                query_submitter(params[:element_type], params[:state], current_user)
              when 'Embargo'
                query_embargo(current_user)
              else
                []
    end
    { result: result }
  rescue StandardError => e
    Publication.repo_log_exception(e, { params: params, current_user: current_user&.id })
    { error: e.message }
  end

  def lookup_ror_data(organization_name, country)
    # Sanitize and prepare the organization name for comparison
    org_name = organization_name.to_s.strip.downcase
    country_name = country.to_s.strip.downcase
    return nil if org_name.blank?

    # Load organization data from JSON cache file if it exists
    organizations_file = Rails.root.join('config', 'organizations_ror.json')
    return nil unless File.exist?(organizations_file)

    organizations_data = JSON.parse(File.read(organizations_file)) rescue nil
    return nil unless organizations_data

    # Try exact match first
    match = organizations_data.find do |org|
      org['name'].to_s.downcase == org_name &&
      (country_name.blank? || org['country'].to_s.downcase == country_name)
    end

    # If no exact match, try fuzzy matching
    if match.nil?
      match = organizations_data.find do |org|
        (org_name.include?(org['name'].to_s.downcase) ||
         org['name'].to_s.downcase.include?(org_name)) &&
        (country_name.blank? || org['country'].to_s.downcase == country_name)
      end
    end

    # Return the ROR ID if found
    match ? match['ror_id'] : nil
  rescue StandardError => e
    Rails.logger.error("Error looking up ROR data: #{e.message}")
    nil
  end

  private

  def query_submitter(element_type, state, current_user)
    if User.reviewer_ids.include?(current_user.id)
      state_sql = state == 'All' || state.empty? ? " state in ('pending', 'reviewed', 'accepted')" : ActiveRecord::Base.send(:sanitize_sql_array, [' state=? ', state])
      type_sql = element_type == 'All' || element_type.empty? ? " element_type in ('Sample', 'Reaction')" : ActiveRecord::Base.send(:sanitize_sql_array, [' element_type=? ', element_type.chop])
      search_scope = User.where(type: 'Person').where(
        <<~SQL
          users.id in (
            select published_by from publications pub where ancestry = '/' and deleted_at is null
            and #{state_sql} and #{type_sql})
        SQL
      )
                         .order('first_name ASC')
    else
      search_scope = User.where(id: current_user.id)
    end
    search_scope.pluck(:id, :first_name, :last_name, :name_abbreviation).map do |id, first_name, last_name, abbr|
      full_name = "#{first_name} #{last_name}"
      { key: id, name: full_name, label: "#{full_name} (#{abbr})" }
    end
  rescue StandardError => e
    Publication.repo_log_exception(e, { element_type: element_type, state: state, current_user: current_user&.id })
    { error: e.message }
  end

  def query_embargo(current_user)
    search_scope = if User.reviewer_ids.include?(current_user.id)
      # Find all collections whose ancestry path starts from a collection with label 'Embargoed Publications from' as root parent
      # Get the id of the root collection
      root_id_sql = "select id::text from collections cx where label = 'Embargoed Publications from'"
      # Find collections whose ancestry matches '/<root_id>/<child_id>/' (i.e., two-level ancestry)
      Collection.where(
        <<~SQL
          ancestry ~ ('^/' || (#{root_id_sql}) || '/[0-9]+/$')
        SQL
      )
    else
      Collection.where(ancestry: current_user.publication_embargo_collection.id)
    end
    result = search_scope.select(
      <<~SQL
        id as key, label as name, label as label
      SQL
    ).order('label ASC')
  rescue StandardError => e
    Publication.repo_log_exception(e, { current_user: current_user&.id })
    { error: e.message }
  end

end
