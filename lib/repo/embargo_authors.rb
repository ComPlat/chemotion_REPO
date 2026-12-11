# frozen_string_literal: true

module Repo
  # Applies one author list, the affiliations of the contributor, or both, to every submission of
  # an embargo bundle.
  #
  # The bundle's own author list is derived, not stored: EmbargoCol#refresh_embargo_metadata
  # rebuilds it as the union of the `creators` of every sample/reaction publication in the
  # collection. Editing the collection publication on its own -- what the review UI's
  # save_repo_authors path does -- is therefore undone by the next refresh. The per-submission
  # blobs are the source of truth, and this is what rewrites them.
  #
  # Two copies of each blob move together, the same pair the sweep in
  # lib/tasks/update_author_affiliation.rake keeps in sync:
  #   * publications.taggable_data                 -- what the DataCite ERB templates render from
  #   * element_tags.taggable_data['publication']  -- what the review UI and EmbargoCol read
  # and the whole publication TREE is rewritten, not only its root: every analysis (and, under a
  # reaction, every sample) carries a copy of the same creators blob -- Repo::Submission stores
  # `@publication_tag.merge(...)` on each one -- and mints its own DOI from it. Leaving the
  # descendants behind would give an element page whose analysis DOIs name different authors.
  #
  # The contributor -- the person who deposited a submission -- is never replaced. Only the
  # affiliations of the one shown in the review modal are applied, and only to the blobs that
  # already name that person; a submission deposited by someone else keeps its contributor.
  class EmbargoAuthors
    include EmbargoBundle

    # Element types that carry an element tag. Analyses are Containers and never get one --
    # Publishing#create_publication_tag returns early for them.
    TAGGED_ELEMENT_TYPES = %w[Sample Reaction].freeze

    # `creator_params` nil leaves every submission's author list as it is, and `contributor` nil
    # leaves every submission's contributor -- each submitter's own by default -- as it is. A given
    # `contributor` is `{ id:, affiliationIds: }`: whose affiliations to apply, and which.
    def initialize(collection, creator_params, current_user, contributor: nil)
      @collection = collection
      @creator_params = creator_params
      @contributor_params = contributor
      @current_user = current_user
      @affiliation_cache = {}
    end

    # Returns the same `{ updated:, skipped:, kept_contributor: }` shape whether or not anything was
    # written, so the caller can always report per submission what happened.
    def apply
      col_pub = editable_collection_publication
      replacement = build_replacement
      result = { updated: [], skipped: [], kept_contributor: [] }

      ActiveRecord::Base.transaction do
        root_publications.each { |pub| apply_to_submission(pub, replacement, result) }
        # The collection's own element tag is unioned back into the bundle metadata by the
        # refresh -- and its contributor wins over the submissions' -- so a removed author or an
        # old contributor affiliation would survive there if it were left alone.
        rewrite_element_tag(@collection.id, 'Collection', replacement)
        col_pub.refresh_embargo_metadata
      end

      result.merge(embargo: col_pub.reload, message: summary(result))
    rescue ArgumentError => e
      { error: e.message }
    rescue StandardError => e
      Publication.repo_log_exception(e, { collection: @collection&.id, user: @current_user&.id })
      { error: e.message }
    end

    private

    # A submission whose contributor is someone else keeps it, and is only written when its author
    # list is being replaced.
    def apply_to_submission(pub, replacement, result)
      return result[:skipped].push(entry(pub)) unless editable?(pub)

      if other_contributor?(pub, replacement[:contributor])
        result[:kept_contributor].push(entry(pub))
        return if replacement[:creators].nil?
      end
      rewrite_tree(pub, replacement)
      result[:updated].push(entry(pub))
    end

    def other_contributor?(pub, applied)
      applied && !own_contributor(pub.taggable_data&.dig('contributors'), applied)
    end

    def summary(result)
      updated = result[:updated].size
      skipped = result[:skipped].size
      kept = result[:kept_contributor].size
      parts = [applied_part(updated, kept)]
      parts << "#{skipped} skipped (already being published)" if skipped.positive?
      parts << "#{kept} kept #{kept == 1 ? 'its' : 'their'} own contributor" if kept.positive?
      "#{parts.join(', ')}."
    end

    # With both halves, a submission that keeps its contributor takes the author list only, so the
    # contributor affiliations reach fewer submissions than the author list does.
    def applied_part(updated, kept)
      submissions = "#{updated} submission#{'s' unless updated == 1}"
      return "#{applied_label} applied to #{submissions}" unless @creator_params && kept.positive?

      "Author list applied to #{submissions}, contributor affiliations to #{updated - kept}"
    end

    def applied_label
      return 'Author list and contributor affiliations' if @creator_params && @contributor_params
      return 'Contributor affiliations' if @contributor_params

      'Author list'
    end

    # An analysis or sample deleted from a submission during review leaves its publication in the
    # tree until the next resubmit destroys it (ReviewProcess#element_submit). It is skipped, as the
    # other tree walkers skip it: its element is gone, which fails the required `belongs_to`.
    def rewrite_tree(root, replacement)
      root.subtree.each do |pub|
        next if pub.element.nil?

        pub.update!(taggable_data: replaced(pub.taggable_data, replacement))
        rewrite_element_tag(pub.element_id, pub.element_type, replacement) if
          TAGGED_ELEMENT_TYPES.include?(pub.element_type)
      end
    end

    def rewrite_element_tag(element_id, element_type, replacement)
      tag = ElementTag.find_or_create_by(taggable_id: element_id, taggable_type: element_type)
      data = tag.taggable_data || {}
      data['publication'] = replaced(data['publication'], replacement)
      tag.update!(taggable_data: data)
    end

    # Replaces the author half, the contributor's affiliations, or both, of a blob and leaves
    # everything else -- license, scheme_only, queued_at, published_by -- exactly as it was.
    def replaced(data, replacement)
      blob = (data || {}).dup
      fresh = []
      if (contributor = own_contributor(blob['contributors'], replacement[:contributor]))
        blob['contributors'] = contributor
        fresh = contributor_affiliation_ids(contributor)
      end
      if (creators = replacement[:creators])
        blob['creators'] = creators.map(&:deep_dup)
        blob['author_ids'] = creators.pluck('id')
        fresh |= creator_affiliation_ids(creators)
      else
        fresh -= creator_affiliation_ids(blob['creators'])
      end
      with_affiliation_maps(blob, fresh)
      relabel_contributor(blob) if contributor
      blob
    end

    # The blob's contributor with the applied affiliation ids, or nil when it names someone else or
    # no one: the person is never replaced, only its affiliations. A blob without an id never
    # matches, though a missing id would read as 0 too.
    def own_contributor(current, applied)
      return unless applied && current.is_a?(Hash) && current['id'].present?
      return unless current['id'].to_i == applied['id']

      current.merge('affiliationIds' => applied['affiliationIds'].dup)
    end

    # The templates print the contributor's own `affiliations` texts when the blob has no RORs. A
    # contributor whose affiliations are applied takes them from the map, so an institute it
    # shares with the authors reads the same for both, not in a second text for the same id.
    def relabel_contributor(blob)
      contributor = blob['contributors']
      contributor['affiliations'] = contributor['affiliationIds'].map { |id| blob['affiliations'][id.to_s] }
    end

    # Both halves share these maps, and the DataCite templates take every <affiliation> text and
    # ROR from them. An id the replaced half uses gets its label and ROR from the Affiliation table,
    # as the people do. Any other id keeps what the blob already says, since the half left out
    # stays as it is: a missing label is added, for the template to print, but a ROR never is.
    # Ids nothing references any more drop out. The authors win an id both halves use: a
    # contributor affiliation the authors share -- the usual case -- leaves their text alone.
    def with_affiliation_maps(blob, fresh)
      aff_ids = creator_affiliation_ids(blob['creators']) | contributor_affiliation_ids(blob['contributors'])
      stored = aff_ids - fresh
      blob['affiliation_ids'] = aff_ids
      blob['affiliations'] = affiliation_labels(stored).merge(kept(blob['affiliations'], stored),
                                                              affiliation_labels(fresh))
      blob['rors'] = kept(blob['rors'], stored).merge(affiliation_rors(fresh))
      blob
    end

    # Keys are strings in the stored blob ("1600"); the ids they are matched against are Integers.
    # A blank value counts as missing: save_repo_authors stores what the browser sends, nulls too.
    def kept(map, ids)
      return {} unless map.is_a?(Hash)

      map.select { |id, value| value.present? && ids.include?(id.to_i) }
    end

    def creator_affiliation_ids(creators)
      Array(creators).flat_map { |creator| Array(creator['affiliationIds']) }.compact.map(&:to_i).uniq
    end

    # `contributors` is a Hash in everything the app publishes, but save_repo_authors also accepts
    # an Array, so both shapes have to be read here.
    def contributor_affiliation_ids(contributors)
      list = contributors.is_a?(Array) ? contributors : [contributors]
      list.flat_map { |entry| entry.is_a?(Hash) ? Array(entry['affiliationIds']) : [] }
          .compact.map(&:to_i).uniq
    end

    # Keys are stringified: that is how they come back out of jsonb, and how both the templates
    # (`pub_tag['affiliations'][aff_id.to_s]`) and the frontend read them.
    def affiliation_labels(ids)
      ids.each_with_object({}) do |id, out|
        aff = affiliation(id)
        out[id.to_s] = aff.output_full if aff
      end
    end

    def affiliation_rors(ids)
      ids.each_with_object({}) do |id, out|
        aff = affiliation(id)
        out[id.to_s] = aff.ror_id if aff&.ror_id.present?
      end
    end

    def affiliation(id)
      return @affiliation_cache[id] if @affiliation_cache.key?(id)

      @affiliation_cache[id] = Affiliation.find_by(id: id)
    end

    def build_replacement
      raise ArgumentError, 'Nothing to apply: give an author list, contributor affiliations, or both.' if
        @creator_params.nil? && @contributor_params.nil?

      { creators: (build_creators unless @creator_params.nil?),
        contributor: (build_contributor unless @contributor_params.nil?) }
    end

    # Only the ids come from the request. Names and ORCIDs are read from the user rows and the
    # affiliation labels from the Affiliation table, so a stale or forged string from the browser
    # cannot end up in a DataCite document.
    def build_creators
      entries = Array(@creator_params).map { |creator| creator.to_h.symbolize_keys }
      raise ArgumentError, 'At least one author is required.' if entries.empty?

      users = authors_for(entries.map { |creator| creator[:id].to_i })
      entries.map { |creator| creator_blob(users[creator[:id].to_i], creator[:affiliationIds]) }
    end

    def authors_for(ids)
      raise ArgumentError, 'The same author is listed twice.' if ids.uniq.size != ids.size

      users = User.where(id: ids, type: %w[Person Collaborator]).index_by(&:id)
      missing = ids - users.keys
      raise ArgumentError, "Unknown author(s): #{missing.join(', ')}." if missing.any?

      users
    end

    # Only the affiliation ids are applied, to the blobs whose contributor has this id; their
    # labels come from the map (relabel_contributor), like the authors' from the Affiliation table.
    def build_contributor
      entry = @contributor_params.to_h.symbolize_keys
      { 'id' => entry[:id].to_i, 'affiliationIds' => known_affiliation_ids(entry[:affiliationIds]) }
    end

    def known_affiliation_ids(affiliation_ids)
      aff_ids = Array(affiliation_ids).map(&:to_i).uniq
      unknown = aff_ids.reject { |id| affiliation(id) }
      raise ArgumentError, "Unknown affiliation(s): #{unknown.join(', ')}." if unknown.any?

      aff_ids
    end

    def creator_blob(user, affiliation_ids)
      aff_ids = known_affiliation_ids(affiliation_ids)
      {
        'givenName' => user.first_name,
        'familyName' => user.last_name,
        'name' => user.name,
        'ORCID' => user.orcid,
        'affiliationIds' => aff_ids,
        'affiliations' => aff_ids.map { |id| affiliation(id).output_full },
        'id' => user.id,
      }
    end
  end
end
