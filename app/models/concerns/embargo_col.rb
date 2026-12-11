module EmbargoCol
  extend ActiveSupport::Concern
  def refresh_embargo_metadata
    return if element_type != 'Collection' || element.nil?

    labels = embargo_submission_labels
    ps, pr = embargo_submissions(labels)

    creators = []
    author_ids = []
    affiliation_ids = []
    contributors = {}
    eids = []
    dois = []
    element_licenses = embargo_element_licenses(ps + pr, labels)
    licenses = element_licenses.pluck(:license)

    (ps + pr)&.each do |pu|
      # A scheme-only reaction has no DOI to list, but its authors are the bundle's too:
      # a bundle of scheme-only reactions alone would have no authors and no contributor.
      unless pu.scheme_only
        eids.push(pu.id)
        if pu.doi.present?
          dois.push({ id: pu.id, element_type: pu.element_type, element_id: pu.element_id,
                      doi: pu.doi.full_doi, state: pu.state })
        end
      end
      ctag = pu.taggable_data || {}
      creators << ctag["creators"]
      author_ids << ctag["author_ids"]
      affiliation_ids << ctag["affiliation_ids"]
      contributors = ctag["contributors"]
    end

    et = ElementTag.find_or_create_by(taggable_id: element_id, taggable_type: element_type)
    et_taggable_data = et.taggable_data || {}
    if et_taggable_data['publication'].present?
      creators << et_taggable_data['publication']["creators"] if et_taggable_data['publication']["creators"] .present?
      author_ids << et_taggable_data['publication']["author_ids"] if et_taggable_data['publication']["author_ids"] .present?
      affiliation_ids << et_taggable_data['publication']["affiliation_ids"] if et_taggable_data['publication']["affiliation_ids"] .present?

      # TODO: Review is needed
      # Preserve the Collection's explicit contributors metadata, rather than randomly inheriting the last child's contributors.
      if et_taggable_data['publication']["contributors"].present?
        contributors = et_taggable_data['publication']["contributors"]
      end
    end

    affiliations = Affiliation.where(id: affiliation_ids.flatten.compact.uniq)
    affiliations_output = {}
    affiliations.each do |aff|
      affiliations_output[aff.id] = aff.output_full
    end

    # On the stored taggable_data, read under a row lock, not on the copy loaded with this record:
    # a release request (Repo::EmbargoReleaseRequest) is written and cleared by single UPDATEs in between,
    # and writing the old copy back would undo them.
    Publication.transaction do
      tag = Publication.where(id: id).lock.pick(:taggable_data) || {}
      tag['creators'] = embargo_creators(creators)
      tag['author_ids'] = author_ids.flatten.uniq
      tag['affiliation_ids'] = affiliation_ids.flatten.uniq
      tag['contributors'] = contributors
      # The bundle licence follows its submissions until the bundle is released.
      if state == Publication::STATE_PENDING
        license = Publication.most_restrictive_license(licenses)
        license ? tag['license'] = license : tag.delete('license')
      end
      tag['affiliations'] = affiliations_output
      tag['eids'] = eids
      tag['element_dois'] = dois
      tag['element_licenses'] = element_licenses
      update!(taggable_data: tag)
    end
    persit_datacite_metadata_xml!
  end

  # Stores element_licenses alone, for a bundle that has not been refreshed since it was
  # added. A full refresh would also rewrite a released bundle's authors, DataCite XML and
  # JSON-LD, which stay as they were released; update_columns keeps updated_at too.
  def backfill_embargo_element_licenses!
    return if element_type != 'Collection' || element.nil?

    labels = embargo_submission_labels
    element_licenses = embargo_element_licenses(embargo_submissions(labels).sum([]), labels)
    # rubocop:disable Rails/SkipsModelValidations
    tag = (taggable_data || {}).merge('element_licenses' => element_licenses.map(&:stringify_keys))
    update_columns(taggable_data: tag)
    # rubocop:enable Rails/SkipsModelValidations
    element_licenses
  end

  private

  # One entry per author, in the order they first appear. The copies of an author differ between
  # the submissions and the collection tag -- the review modal adds an `affiliations` key, and a
  # submission may name other affiliations -- so `uniq` on whole hashes listed the author once per
  # copy. The first copy is kept, with the affiliations of every copy, and fills any field it lacks
  # from a later one -- an ORCID linked after an earlier submission would be lost otherwise.
  def embargo_creators(creators)
    merged = {}
    creators.flatten.compact.each do |creator|
      key = creator['id'] || creator
      next merged[key] = creator.dup unless (seen = merged[key])

      seen['affiliationIds'] = Array(seen['affiliationIds']) | Array(creator['affiliationIds'])
      creator.each { |field, value| seen[field] = value if seen[field].blank? && value.present? }
    end
    merged.values
  end

  def embargo_submission_labels
    { 'Sample' => element.samples.pluck(:id, :short_label).to_h,
      'Reaction' => element.reactions.pluck(:id, :short_label).to_h }
  end

  # The bundle's sample and reaction publications, with their DOIs preloaded.
  def embargo_submissions(labels)
    %w[Sample Reaction].map do |type|
      Publication.where(element_type: type, ancestry: '/', element_id: labels[type].keys).includes(:doi).to_a
    end
  end

  # Every submission with its DOI and own licence, for the Info. and DOIs modal, and its
  # state, for the counts on the embargo overview. Unlike element_dois this includes
  # scheme-only reactions, without a DOI: theirs is reserved but never registered at
  # DataCite (see Publication#datacite_enabled?).
  def embargo_element_licenses(pubs, labels)
    pubs.map do |pu|
      { id: pu.id, element_type: pu.element_type, element_id: pu.element_id, state: pu.state,
        label: labels[pu.element_type][pu.element_id],
        doi: (pu.doi&.full_doi unless pu.scheme_only), scheme_only: pu.scheme_only,
        license: Publication.effective_license(pu.taggable_data&.dig('license')) }
    end
  end
end
