# frozen_string_literal: true

module Repo
  # Adds analyses to scheme-only reactions that were submitted before the
  # submission could carry any.
  #
  # The scheme-only submit dialog used to send no analyses, so those submissions
  # hold none even where the original reaction has some. For each submission
  # still in review, this copies the original's analyses onto the submitted copy:
  # reaction analyses onto the reaction, product analyses onto the matching
  # product. ReviewProcess#element_submit then gives each one its publication and
  # a reserved DOI, as it does for an analysis added during review. Those
  # publications take the reaction's taggable_data, scheme_only included, so the
  # DOIs are never registered.
  #
  # An analysis is copied only when a submission would accept it and it is not
  # published already: it has an ontology term, and a product analysis is also
  # Confirmed and has a dataset. The NMR plausibility check the dialog runs on
  # product analyses is not repeated here.
  #
  # Each submission is written in its own transaction, but the attachment files
  # Usecases::Attachments::Copy writes and the preview images element_submit
  # writes are not: a submission that fails leaves them behind as unreferenced
  # files.
  class SchemeOnlyAnalysesBackfill
    OPEN_STATES = [Publication::STATE_PENDING, Publication::STATE_REVIEWED, Publication::STATE_ACCEPTED].freeze
    KIND_PATTERN = /^\w{3,4}:\d{6,7}\s\|\s\w+/.freeze

    Row = Struct.new(:publication_id, :reaction_id, :copied, :note, keyword_init: true)

    attr_reader :rows

    def initialize(published_by: nil, publication_ids: nil, dry_run: true, out: $stdout)
      @published_by = published_by
      @publication_ids = publication_ids
      @dry_run = dry_run
      @out = out
      @rows = []
    end

    def run
      publications.find_each do |pub|
        @rows << ActiveRecord::Base.transaction(requires_new: true) { backfill(pub) }
      rescue StandardError => e
        @rows << Row.new(publication_id: pub.id, reaction_id: pub.element_id, copied: 0, note: "failed: #{e.message}")
      end
      report
      @rows
    end

    def publications
      scope = Publication.where(element_type: 'Reaction', ancestry: '/', state: OPEN_STATES)
                         .where("taggable_data->>'scheme_only' = 'true'")
      scope = scope.where(published_by: @published_by) if @published_by
      scope = scope.where(id: @publication_ids) if @publication_ids
      scope
    end

    private

    def backfill(pub)
      copy = pub.element
      original = pub.original_element
      return row(pub, 0, 'skipped: original or copy is gone') unless copy && original

      pairs, unmatched = candidates(original, copy)
      note = unmatched.empty? ? '' : " (no copy found for product #{unmatched.join(', ')})"
      return row(pub, 0, "nothing to add#{note}") if pairs.empty?
      # Files are written outside the transaction, so a dry run stops here.
      return row(pub, pairs.size, "would add#{note}") if @dry_run

      add(pub, copy, pairs)
      row(pub, pairs.size, "added#{note}")
    end

    def add(pub, copy, pairs)
      pairs.each { |target, analysis| copy_analysis(target, analysis, pub.published_by) }
      copy.products.each { |product| product.update_tag!(analyses_tag: true) }
      Repo::ReviewProcess.new({ type: 'reaction', id: copy.id }, pub.published_by).element_submit(pub.reload)
      sync_child_states(pub.reload)
    end

    # element_submit creates the new publications pending. Every review action follows
    # it with Publication#update_state, which brings the whole tree to the root's state;
    # without that, an accepted root's new children skip every publishing transition.
    def sync_child_states(pub)
      attrs = { state: pub.state }
      attrs[:accepted_at] = pub.accepted_at if pub.state == Publication::STATE_ACCEPTED
      pub.descendants.where.not(state: pub.state).update_all(attrs) # rubocop:disable Rails/SkipsModelValidations
    end

    # [target element on the copy, analysis of the original] for every analysis to add,
    # and the ids of the original products with analyses but no copy to put them on.
    def candidates(original, copy)
      pairs = original.analyses.select { |a| eligible?(a, product: false) }.map { |a| [copy, a] }
      unmatched = []
      original.products.each do |product|
        product_pairs = product_candidates(product, copy)
        product_pairs.nil? ? unmatched << product.id : pairs.concat(product_pairs)
      end
      [pairs, unmatched]
    end

    # nil when the product has analyses to add but no copy to put them on.
    def product_candidates(product, copy)
      analyses = product.analyses.select { |a| eligible?(a, product: true) }
      return [] if analyses.empty?

      target = copy_product(product, copy)
      target && analyses.map { |a| [target, a] }
    end

    # The submission records the copy on the original's tag, but a later submission
    # of the same sample (also as a reactant elsewhere) overwrites it. The copy is a
    # dup of the original, so a product of the copy with the same molecule will do
    # when it is the only one. A product without the tag was added to the original
    # after the submission, and has no copy.
    def copy_product(product, copy)
      copy_id = product.tag&.taggable_data&.dig('public_sample')
      return if copy_id.blank?

      copy.products.find { |s| s.id == copy_id } || same_molecule_product(product, copy)
    end

    def same_molecule_product(product, copy)
      same = copy.products.select { |s| s.molecule_id == product.molecule_id }
      same.first if same.size == 1
    end

    # As the dialog's analysisPublishable: the reaction level only checks the type.
    def eligible?(analysis, product:)
      meta = analysis.extended_metadata || {}
      return false if published?(analysis, meta) || !meta['kind'].to_s.match?(KIND_PATTERN)
      return true unless product

      meta['status'] == 'Confirmed' && analysis.children.exists?(container_type: 'dataset')
    end

    def published?(analysis, meta)
      meta['public_analysis'].present? || analysis.tag&.taggable_data&.dig('public_analysis').present?
    end

    def copy_analysis(target, analysis, user_id)
      analyses = Container.analyses_container(target.container.id).first
      new_ana = analyses.children.create!(name: analysis.name, container_type: analysis.container_type,
                                          description: analysis.description)
      new_ana.update!(extended_metadata: (analysis.extended_metadata || {}).except('publish'))
      copy_datasets(analysis, new_ana, user_id)
      mark_published(analysis, new_ana)
    end

    def copy_datasets(analysis, new_ana, user_id)
      analysis.children.where(container_type: 'dataset').find_each do |ds|
        new_ds = new_ana.children.create!(container_type: 'dataset', name: ds.name,
                                          extended_metadata: ds.extended_metadata)
        new_ds.copy_dataset(ds)
        Usecases::Attachments::Copy.execute!(ds.attachments, new_ds, user_id) if ds.attachments.present?
      end
    end

    # As Publishing#tag_as_published does, so the original reads as published.
    def mark_published(analysis, new_ana)
      tag = analysis.tag
      tag.update!(taggable_data: (tag.taggable_data || {}).merge(public_analysis: new_ana.id))
      meta = (analysis.extended_metadata || {}).except('publish').merge('public_analysis' => new_ana.id)
      analysis.update!(extended_metadata: meta)
    end

    def row(pub, copied, note)
      Row.new(publication_id: pub.id, reaction_id: pub.element_id, copied: copied, note: note)
    end

    def report
      @rows.each do |r|
        @out.puts format('publication %<pub>-7s reaction %<rxn>-8s analyses %<n>-3s %<note>s',
                         pub: r.publication_id, rxn: r.reaction_id, n: r.copied, note: r.note)
      end
      total = @rows.sum(&:copied)
      summary = "#{total} analyses in #{@rows.count { |r| r.copied.positive? }} of #{@rows.size} submissions"
      @out.puts @dry_run ? "DRY RUN, nothing written: #{summary}" : summary
    end
  end
end
