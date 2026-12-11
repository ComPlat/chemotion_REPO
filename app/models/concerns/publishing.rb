module Publishing
  # Net::FTP#puttextcontent lives in config/initializers/net_ftp.rb — defining
  # it here shadowed the stdlib class instead of reopening it.

  extend ActiveSupport::Concern

  included do
    attr_accessor :previous_version
    has_one :publication, as: :element
    has_one :publication_as_source, as: :original_element
    has_one :doi, as: :doiable
    before_save :check_doi
    before_destroy :remove_from_previous_version
    if is_a?(Reaction) || is_a?(Sample) || is_a?(Container)
    validates :creator, presence: true
    end
  end

  def links
    if is_a?(Reaction) || is_a?(Sample)
      self.container ? self.container.links : Container.none
    elsif is_a?(Container)
      Container.links_for_root(self.id)
    else
      Container.none
    end
  end

  def publication_tag
    tag.taggable_data['publication']
  end

  def reserve_suffix
    return if is_a?(Container)

    return Doi.create_for_element!(self, doi_inchikey) unless (d = self.doi)
    return d if doi_current?(d)

    d.update!(doiable: nil)
    Doi.create_for_element!(self, doi_inchikey)
  end

  def reserve_suffix_analyses(as = Container.none)
    return if self.is_a?(Container)

    ids = as.map(&:id)
    if self.is_a?(Sample)
      ik = self.molecule.inchikey
      analysis_set = self.analyses.where(id: ids)
    elsif self.is_a?(Reaction)
      ik = self.products_short_rinchikey_trimmed
      analysis_set = self.analyses.where(id: ids) |
      Container.where(id: (self.samples.map(&:analyses).flatten.map(&:id) & ids))
    end

    analysis_set.each do |analysis|
      if (doi = analysis.doi)
        type = analysis.extended_metadata['kind'].delete(' ')
        if (Doi.structure_key(doi&.inchikey) != ik) || (type != doi&.analysis_type)
          doi.update!(doiable: nil)
          doi = Doi.create_for_analysis!(analysis)
        end
      else
        doi = Doi.create_for_analysis!(analysis)
      end
    end
  end

  ### for all
  # nil for a scheme-only element, whose reserved DOI is never registered (Publication#public_doi).
  def full_doi
    return nil if publication&.scheme_only
    return nil unless (d = Doi.find_by(doiable: self))
    d.full_doi
  end

  ## for all
  def generate_doi(version)
    if self.is_a?(Container)
      type = self.extended_metadata['kind'].delete(' ') if self.extended_metadata['kind']
      version_str = version.to_i == 0 ? "" : "." + version.to_s
      term_id = (type || '').split('|').first.sub!(':','')
      if self.root.containable.respond_to? :molecule
        ds_version = self.root.containable.molecule.inchikey + "/" + term_id + version_str
      elsif self.root.containable.respond_to? :products_short_rinchikey_trimmed
        ds_version = "reaction/" + self.root.containable.products_short_rinchikey_trimmed+ "/" + term_id + version_str
      else
        ds_version =  term_id + version_str
      end
      "#{Repo::Datacite::Mds.new.doi_prefix}/#{ds_version}"
    else
      version_str = version.to_i.zero? ? '' : '.' + version.to_s
      inchikey_version = self.molecule.inchikey + version_str
      "#{Repo::Datacite::Mds.new.doi_prefix}/#{inchikey_version}"
    end
  end

  def create_publication_tag(contributor, author_ids, license)
    return if self.is_a?(Container)

    authors = User.where(id: author_ids, type: %w(Person Collaborator))
                    .includes(:affiliations)
                    .order(Arel.sql("position(users.id::text in '#{author_ids}')"))
    affiliations = authors.map(&:current_affiliations)
    affiliations_output = {}
    affiliations.flatten.each do |aff|
      affiliations_output[aff.id] = aff.output_full
    end
    publication = {
      published_by: author_ids[0],
      author_ids: author_ids,
      creators: authors.map { |author|
        {
          'givenName' => author.first_name,
          'familyName' => author.last_name,
          'name' => author.name,
          'ORCID' => author.orcid,
          'affiliationIds' => author.current_affiliations.map(&:id),
          'id' => author.id
        }
      },
      contributors: {
        'givenName' => contributor.first_name,
        'familyName' => contributor.last_name,
        'name' => contributor.name,
        'ORCID' => contributor.orcid,
        'affiliations' => contributor.current_affiliations.map{ |aff| aff.output_full },
        'affiliationIds' => contributor.current_affiliations.map{ |aff| aff.id },
        'id' => contributor.id
      },
      affiliations: affiliations_output,
      affiliation_ids: affiliations.map { |as| as.map(&:id) },
      queued_at: DateTime.now,
      license: license
    }
    et = self.tag
    et.update!(
      taggable_data: (et.taggable_data || {}).merge(publication: publication)
    )
  end

  ##
  # Update the tag['publication'] for a (being) published public sample

  def update_publication_tag(**args)
    return if self.is_a?(Container)

    data = args.slice(
      :doi_reg_at, :pubchem_reg_at, :published_at, :sample_version, :doi, :chem_first
    )
    et = self.tag
    td = et.taggable_data
    td['publication'].merge!(data)

    ## update molecule tag
    # Not for a product of a scheme-only reaction: its DOI is never registered, and
    # the molecule would link to it as published here first.
    if self.is_a?(Sample) && !publication&.scheme_only
      mt = self.molecule.tag
      mt_data = mt.taggable_data || {}
      # chemotion_first unless already chemotion_first
      mt_data['chemotion'] ||= {}

      if args[:chem_first] && mt_data['chemotion']['chemotion_first'].blank?
        mt_data['chemotion']['chemotion_first'] = args[:chem_first]
      end

      mt_data['chemotion']['doi'] = args[:doi] unless mt_data['chemotion']['doi'].present?
      mt_data['chemotion']['last_published_at'] = args[:published_at]

      mt.update!(taggable_data: mt_data)
    end
    et.save!
  end

  ##
  # Update the tag of the original sample (and of its analysis) used for publication

  def tag_as_published(pub_sample, ori_analyses)
    return if self.is_a?(Container)
    et = self.tag
    publish_pending = !et.taggable_data&.key?('previous_version')
    if (pub_sample.is_a? Reaction)
      et.update!(
        taggable_data: (et.taggable_data || {}).merge(public_reaction: pub_sample.id, publish_pending: publish_pending)
      )
    else
      et.update!(
        taggable_data: (et.taggable_data || {}).merge(public_sample: pub_sample.id, publish_pending: publish_pending)
      )
    end

    ori_analyses.each do |analysis|
      analysis.reload
      aid = pub_sample.analyses.select { |a| a.extended_metadata == analysis.extended_metadata }&.first&.id || true
      at = analysis.tag
# byebug

      at.update!(
        taggable_data: (at.taggable_data || {}).merge(public_analysis: aid)
      )
      xm = analysis.extended_metadata
      xm.delete('publish')
      xm['public_analysis'] = aid
      analysis.update!(extended_metadata: xm)
    end
  end

  def tag_as_new_version(previous_element, scheme_only: false)
    previous_license = previous_element&.tag&.taggable_data['publication']['license']
    previous_users = previous_element&.tag&.taggable_data['publication']['creators']

    element_tag = self.tag
    element_tag.update!(
      taggable_data: (element_tag.taggable_data || {}).merge(
        previous_version: {
          id: previous_element.id,
          doi: {
            id: previous_element&.doi&.id
          },
          license: previous_license,
          scheme_only: scheme_only,
          users: previous_users
        }
      )
    )
  end

  def tag_replace_in_publication
    element_tag = self.tag
    element_tag.update!(
      taggable_data: (element_tag.taggable_data || {}).merge(
        replace_in_publication: true
      )
    )
  end

  def untag_replace_in_publication
    element_tag = self.tag

    taggable_data = element_tag.taggable_data || {}
    taggable_data.delete('replace_in_publication')

    element_tag.update!(
      taggable_data: taggable_data
    )
  end

  def update_versions_tag
    element_tag = self.tag

    if element_tag.taggable_data['new_version'].nil?
      # recursively find all versions of the latest element
      versions = self.find_versions
    else
      # copy the list of versions from the latest element
      new_version = self.class.find_by(id: element_tag.taggable_data['new_version']['id'])
      versions = new_version&.tag&.taggable_data['versions']
    end

    element_tag.update!(
      taggable_data: (element_tag.taggable_data || {}).merge(
        versions: versions
      )
    )

    # call this method recursively for all versions
    unless element_tag.taggable_data['previous_version'].nil?
      previous_version = self.class.find_by(id: element_tag.taggable_data['previous_version']['id'])
      previous_version.update_versions_tag
    end
  end

  def find_versions
    element_tag = self.tag
    versions = [self.id]

    unless element_tag.taggable_data['previous_version'].nil?
      previous_version = self.class.find_by(id: element_tag.taggable_data['previous_version']['id'])
      versions += previous_version.find_versions
    end

    return versions
  end

  def tag_as_previous_version(new_element)
    element_tag = self.tag
    element_tag.update!(
      taggable_data: (element_tag.taggable_data || {}).merge(
        new_version: {
          id: new_element.id
        })
    )
  end

  def untag_as_previous_version
    element_tag = self.tag
    taggable_data = element_tag.taggable_data || {}
    taggable_data.delete('new_version')
    element_tag.update!(taggable_data: taggable_data)
  end

  def get_new_version_short_label
    m = self.previous_version.short_label.match /^(.*)-V(\d+)$/
    if m
      # increment the version part of the short_label of the previous version
      version = Integer(m[2]) + 1
      self.short_label = "#{m[1]}-V#{version}"
    else
      # append "-V1" to the short_label of the previous version
      self.short_label = "#{self.previous_version.short_label}-V1"
    end
  end

  def tag_reserved_suffix(ori_analyses)
    return if self.is_a?(Container)

    et = self.tag
    et.update!(
      taggable_data: (et.taggable_data || {}).merge(reserved_doi: self.doi.full_doi)
    )
    ori_analyses.each do |analysis|
      at = analysis.tag
      d = analysis.doi.full_doi
      at.update!(
        taggable_data: (at.taggable_data || {}).merge(reserved_doi: d)
      )
      xm = analysis.extended_metadata
      xm['reserved_doi'] = d
      xm['publish'] = true
      analysis.update!(extended_metadata: xm)
    end
  end

  def untag_reserved_suffix()
    return if self.is_a?(Container)

    et = self.tag
    taggable_data = et.taggable_data || {}
    taggable_data.delete('reserved_doi')
    et.update!(taggable_data: taggable_data)

    self.analyses.each do |analysis|
      at = analysis.tag
      td = at.taggable_data
      td.delete('reserved_doi')
      at.update!(taggable_data: td)

      xm = analysis.extended_metadata
      xm.delete('reserved_doi')
      analysis.update!(extended_metadata: xm)
    end
  end

  # A reserved DOI encodes the element's structure -- a sample's inchikey, a
  # reaction's product rinchikey, an analysis' ontology term -- so it stops
  # describing the element the moment that structure is edited. Release the
  # stale reservation and, when a publication is depending on it, put a
  # matching one in its place.
  def check_doi
    d = self.doi
    return true if d.nil? || doi_current?(d)
    # a sample only invalidates its reservation by changing structure
    return true if self.is_a?(Sample) && !molecule_id_changed?
    return true if self.is_a?(Container) && !analysis_doi_resyncable?

    resync_doi(d)
    # the reaction's key is built from its products, so theirs moved too
    self.products.each(&:resync_doi) if self.is_a?(Reaction)
    true
  end

  # An analysis keeps whatever it was published with once the submission is out
  # the door.
  def analysis_doi_resyncable?
    self.container_type == 'analysis' && self.publication&.state != Publication::STATE_COMPLETED
  end

  # The inchikey a fresh reservation for this element would carry.
  def doi_inchikey
    case self
    when Sample then self.molecule&.inchikey
    when Reaction
      rinchikey = self.products_short_rinchikey_trimmed
      "reaction/#{rinchikey}" if rinchikey.present?
    end
  end

  # Whether a DOI reserved for this element goes under Doi.scheme_only_key: it is published
  # scheme-only, or about to be, as a product of a scheme-only reaction or an analysis of one.
  # Looked up rather than read through the associations: a reservation is often made just before
  # the publication is created, and a cached empty association would hide it from later reads.
  def scheme_only_doi?
    return false if is_a?(Collection)

    pub = Publication.find_by(element: self)
    return pub.scheme_only if pub

    case self
    when Sample then Publication.where(element_type: 'Reaction', element_id: reactions.select(:id)).any?(&:scheme_only)
    when Container then (root = root_element).respond_to?(:scheme_only_doi?) && root.scheme_only_doi?
    else false
    end
  end

  # Doi.create_for_analysis! falls back to 'nd' for a blank kind; mirror that
  # here so a kind-less analysis does not look permanently out of date.
  def doi_analysis_type
    self.extended_metadata['kind'].to_s.delete(' ').presence || 'nd'
  end

  # Does the reservation still describe the element?
  def doi_current?(reserved = self.doi)
    return false if reserved.nil?
    return reserved.analysis_type == doi_analysis_type if self.is_a?(Container)

    ik = doi_inchikey
    # nothing to compare against yet -- leave the reservation alone
    ik.blank? || Doi.structure_key(reserved.inchikey) == ik
  end

  # A registered DOI is DataCite's to keep, not ours to hand back.
  def doi_registered?(reserved = self.doi)
    reserved.present? && (reserved.minted? || reserved.minted_at.present?)
  end

  # Drop a DOI reservation that no longer matches this element, then reserve a
  # replacement if a publication is depending on it.
  #
  # Releasing on its own is enough for a draft -- it gets a fresh reservation
  # from #reserve_suffix when it is submitted. A published element is
  # different: publications.doi_id points at the very row being released, while
  # #doi resolves through `has_one :doi, as: :doiable`. Releasing without
  # replacing leaves the publication pointing at an orphan and the element
  # rendering with no DOI at all.
  def resync_doi(stale = self.doi)
    return if stale.nil? || doi_current?(stale) || doi_registered?(stale)

    if self.is_a?(Container)
      unassociate_doi(stale)
    else
      stale.update!(doiable: nil)
      untag_reserved_suffix
    end
    # `has_one :doi, as: :doiable` autosaves on after_save: left loaded, it
    # writes the owner back onto the row we just released and the detach never
    # reaches the database.
    self.association(:doi).reset

    pub = self.publication
    return if pub.nil? || pub.state == Publication::STATE_COMPLETED

    reserve_replacement_doi(pub)
  rescue StandardError => e
    # a DOI reservation must never abort the save that triggered it
    Rails.logger.error("check_doi: no replacement DOI for #{self.class.name}/#{self.id}: #{e.message}")
  end

  def reserve_replacement_doi(pub)
    if self.is_a?(Container)
      fresh = Doi.create_for_analysis!(self)
      pub.update!(doi: fresh)
      tag_reserved_doi(fresh.full_doi)
      return
    end

    pub.update!(doi: Doi.create_for_element!(self, doi_inchikey))
    self.association(:doi).reload
    resync_analyses_dois
    tag_reserved_suffix(self.analyses)
  end

  # The analyses' suffixes are built from the element's key as well, so they
  # move with it. Not #reserve_suffix_analyses: that lets Doi.create_for_analysis!
  # derive the key from `analysis.root_element`, which re-reads this element
  # from the database -- still the pre-edit structure while we sit in its
  # before_save.
  def resync_analyses_dois
    ik = doi_inchikey

    self.analyses.order(:id).each do |analysis|
      stale = analysis.doi
      next if stale && Doi.structure_key(stale.inchikey) == ik && stale.analysis_type == analysis.doi_analysis_type
      next if doi_registered?(stale)

      stale&.update!(doiable: nil)
      fresh = Doi.create_for_analysis!(analysis, ik)
      analysis.publication&.update!(doi: fresh)
    end
  end

  def auto_set_short_label_version
    self.short_label = get_new_version_short_label
  end

  ## for Container -- counterpart of #unassociate_doi. Assigns extended_metadata
  ## in place because this runs inside the container's own before_save.
  def tag_reserved_doi(full_doi)
    at = self.tag
    at.update!(taggable_data: (at.taggable_data || {}).merge(reserved_doi: full_doi))
    self.extended_metadata['reserved_doi'] = full_doi
  end

  ## for Container
  def unassociate_doi(d = self.doi)
    d.update(doiable: nil) unless d.nil?
    self.extended_metadata.delete('reserved_doi')
    at = self.tag
    at.taggable_data.delete('reserved_doi')
    at.save
  end
end
