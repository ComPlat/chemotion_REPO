# frozen_string_literal: true

module Repo
  # Maintains the literature references of every submission in an embargo bundle at once.
  #
  # A reference hangs off an element, not off a publication: it is a Literal row pointing a
  # Literature at the sample or reaction, and the DataCite document of that element renders it as
  # a relatedIdentifier (Publication#literals_sql). The bundle has no references of its own -- the
  # collection template renders none -- so the list shown for a bundle is the union of its
  # submissions' references, and every edit writes one Literal per submission.
  #
  # Only the root element of a submission is written. A reaction page already lists the
  # references of its products next to its own, so repeating one on the products would show it
  # twice; the per-submission "Add reference" button attaches to the root in the same way.
  #
  # Applying is additive: a submission keeps the references it has on its own (the source
  # literature of one sample, say). Only an explicit removal takes one off every submission.
  class EmbargoReferences
    include EmbargoBundle

    # 'detail' while under review; 'public' once ReviewProcess#public_literature has run, or when
    # the reference was added from a published page. Both are the element's references.
    CATEGORIES = %w[detail public].freeze

    # The citation types Publication#literals_sql turns into a DataCite relation type.
    LITYPES = %w[citedOwn citedRef referTo].freeze

    def initialize(collection, current_user)
      @collection = collection
      @current_user = current_user
    end

    # The bundle's references, each with the submissions that cite it and under which type, and
    # the submissions themselves, so the page can tell which ones a reference is missing from.
    def list
      literals = literals_of(roots).group_by(&:literature_id)
      literatures = Literature.where(id: literals.keys).index_by(&:id)
      # A soft-deleted Literature is gone from every element page, so it is left out here too.
      references = literals.filter_map { |id, rows| reference(literatures[id], rows) if literatures[id] }

      { references: references.sort_by { |ref| [-ref[:elements].size, ref[:id]] },
        submissions: roots.map { |pub| entry(pub).merge(editable: editable?(pub)) } }
    end

    # Puts one reference on every submission under one citation type. A submission that already
    # cites it under another type has the type corrected, so the bundle ends up with a single one.
    def apply(ref)
      editable_collection_publication
      litype = citation_type(ref[:litype])
      literature = find_literature(ref)
      result = { updated: [], unchanged: [], skipped: [] }

      ActiveRecord::Base.transaction do
        roots.each { |pub| apply_to_submission(pub, literature, litype, result) }
      end
      list.merge(result, message: summary('applied to', result))
    rescue ArgumentError => e
      { error: e.message }
    rescue StandardError => e
      failed(e)
    end

    def remove(literature_id)
      editable_collection_publication
      result = { updated: [], unchanged: [], skipped: [] }

      ActiveRecord::Base.transaction do
        roots.each { |pub| remove_from_submission(pub, literature_id, result) }
      end
      list.merge(result, message: summary('removed from', result))
    rescue ArgumentError => e
      { error: e.message }
    rescue StandardError => e
      failed(e)
    end

    private

    def roots
      @roots ||= root_publications
    end

    def apply_to_submission(pub, literature, litype, result)
      literals = element_literals(pub, literature.id)
      return result[:unchanged].push(entry(pub)) if literals.map(&:litype) == [litype]
      return result[:skipped].push(entry(pub)) unless editable?(pub)

      cite_once(pub, literals, literature, litype)
      touched(pub, result)
    end

    # Leaves exactly one Literal for the reference on the element, under the given type.
    def cite_once(pub, literals, literature, litype)
      keep = literals.find { |row| row.litype == litype } || literals.first
      (literals - [keep]).each(&:destroy!)
      return keep.update!(litype: litype) if keep

      Literal.create!(literature_id: literature.id, element_type: pub.element_type,
                      element_id: pub.element_id, user_id: @current_user.id,
                      litype: litype, category: 'detail')
    end

    def remove_from_submission(pub, literature_id, result)
      literals = element_literals(pub, literature_id)
      return if literals.empty?
      return result[:skipped].push(entry(pub)) unless editable?(pub)

      literals.each(&:destroy!)
      touched(pub, result)
    end

    # Same as the literature API does after an edit, so anything keyed on the element's
    # updated_at sees the change.
    def touched(pub, result)
      pub.element.touch # rubocop:disable Rails/SkipsModelValidations
      result[:updated].push(entry(pub))
    end

    def literals_of(publications)
      scopes = publications.group_by(&:element_type).map do |type, pubs|
        Literal.where(element_type: type, element_id: pubs.map(&:element_id))
      end
      return [] if scopes.empty?

      scopes.reduce(:or).where(category: CATEGORIES).order(:id).to_a
    end

    def element_literals(pub, literature_id)
      Literal.where(element_type: pub.element_type, element_id: pub.element_id,
                    literature_id: literature_id, category: CATEGORIES).order(:id).to_a
    end

    def reference(literature, rows)
      elements = rows.group_by { |row| [row.element_type, row.element_id] }.map do |(type, id), lits|
        { id: id, type: type, litypes: lits.map(&:litype).uniq }
      end
      literature.slice(:id, :title, :doi, :url, :isbn, :refs).symbolize_keys
                .merge(litypes: rows.map(&:litype).uniq, elements: elements)
    end

    def citation_type(litype)
      raise ArgumentError, "Unknown citation type: #{litype}." unless LITYPES.include?(litype)

      litype
    end

    # A reference already in the bundle is picked by id. A new one is matched on its DOI first,
    # so adding a paper that some submissions already cite widens that entry instead of listing
    # a twin of it; otherwise it is found or created the way the literature API does.
    def find_literature(ref)
      return Literature.find_by(id: ref[:id]) || raise(ArgumentError, 'Unknown reference.') if ref[:id].present?

      literature = bundle_literature_with_doi(ref[:doi]) || new_literature(ref)
      # The row may be shared with elements outside the bundle: fill its citation text in, never
      # overwrite one that is there.
      refs = ref[:refs].to_h.compact
      literature.update!(refs: refs) if refs.present? && literature.refs.blank?
      literature
    end

    def new_literature(ref)
      if %i[doi title url].all? { |key| ref[key].blank? }
        raise ArgumentError, 'A reference needs a DOI, a title or a URL.'
      end

      Literature.find_or_create_by!(doi: ref[:doi], url: ref[:url], title: ref[:title], isbn: ref[:isbn])
    end

    # Literature#sanitize_doi stores the bare "10.x/y" form, so the input is reduced the same way.
    def bundle_literature_with_doi(raw_doi)
      doi = raw_doi.to_s[/10\.\S+/]
      return if doi.nil?

      Literature.where(id: literals_of(roots).map(&:literature_id))
                .where('lower(doi) = ?', doi.downcase).order(:id).first
    end

    def summary(action, result)
      updated = result[:updated].size
      parts = ["Reference #{action} #{updated} submission#{'s' unless updated == 1}"]
      parts << "#{result[:unchanged].size} already up to date" if result[:unchanged].any?
      parts << "#{result[:skipped].size} skipped (already being published)" if result[:skipped].any?
      "#{parts.join(', ')}."
    end

    def failed(error)
      Publication.repo_log_exception(error, { collection: @collection&.id, user: @current_user&.id })
      { error: error.message }
    end
  end
end
