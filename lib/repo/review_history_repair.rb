# frozen_string_literal: true

module Repo
  # Repairs root publications whose review history disagrees with the
  # publication state.
  #
  # `Repo::ReviewProcess#process` used to commit `save_comments` -- which
  # rewrites the trailing history node and appends the placeholder for the next
  # step -- before running `process_*`, which is what actually moves
  # `publications.state`. Nothing wrapped the two, so any failure inside
  # `element_submit` (a missing DOI, a failing `Publication.create!`, ...) left
  # the history one step ahead of the state.
  #
  # That combination deadlocks the element: `RepoReviewModal` enables its button
  # from the trailing node's `state`, while the reviewing API authorizes from
  # `publications.state`, so the reviewer sees a disabled button and the
  # submitter gets a 401.
  #
  # `publications.state` is the source of truth here -- it is what moved the
  # element between collections and what the review list filters on -- so the
  # repair rewinds the trailing placeholder to match it. The action itself is
  # NOT replayed: whoever hit the error has to redo it once the history is
  # coherent again.
  #
  # Accepted publications carry a second, older mismatch: before August 2025
  # Accept picked the next placeholder from the state it was leaving, so it left
  # one after the accepted node (`revising/reviewed` on every row seen). Revert
  # is enabled from that same trailing node, so it stays disabled until the
  # placeholder is dropped -- whichever placeholder it is, as long as the Accept
  # itself comes right before it.
  class ReviewHistoryRepair
    # The node `save_comments` appends for "what happens next" in each state.
    PLACEHOLDER = {
      Publication::STATE_PENDING => { 'action' => 'reviewing', 'type' => 'reviewed',
                                      'state' => Publication::STATE_PENDING },
      Publication::STATE_REVIEWED => { 'action' => 'revising', 'type' => 'submit',
                                       'state' => Publication::STATE_REVIEWED },
    }.freeze

    # The live review states deadlock, and so does accepted, which Revert starts
    # from. Terminal states carry the same mismatch on a lot of historical rows,
    # where it is cosmetic; they are reported but never rewritten.
    REPAIRABLE_STATES = [*PLACEHOLDER.keys, Publication::STATE_ACCEPTED].freeze

    # A placeholder is a node nobody has acted on yet. Anything else records a
    # real action and must not be overwritten.
    PLACEHOLDER_KEYS = %w[action type state].freeze

    MISMATCH_SQL = <<~SQL.squish
      jsonb_typeof(review->'history') = 'array'
      AND jsonb_array_length(review->'history') > 0
      AND (review->'history'->-1->>'state') IS DISTINCT FROM publications.state
    SQL

    Finding = Struct.new(:publication_id, :element_type, :element_id, :state, :was, :now, :skip_reason,
                         keyword_init: true) do
      def repairable?
        skip_reason.nil?
      end
    end

    attr_reader :findings

    def initialize(publication_id: nil, dry_run: true, out: $stdout)
      @root_id = publication_id && Publication.find(publication_id).root.id
      @dry_run = dry_run
      @out = out
      @findings = []
    end

    def run
      ActiveRecord::Base.transaction do
        scope.find_each { |pub| repair(pub) }

        raise ActiveRecord::Rollback if @dry_run
      end

      report
      @findings
    end

    private

    def scope
      rel = Publication.where(ancestry: '/').where(MISMATCH_SQL).order(:id)
      @root_id ? rel.where(id: @root_id) : rel
    end

    def repair(pub)
      history = pub.review['history']
      finding = build_finding(pub, history)
      @findings << finding
      return unless finding.repairable?

      review = pub.review.deep_dup
      if accepted?(pub)
        review['history'].pop
      else
        review['history'][-1] = PLACEHOLDER[pub.state].dup
      end
      # a data repair: no validation, callback or state machine may fire
      pub.update_columns(review: review) # rubocop:disable Rails/SkipsModelValidations
    end

    # `now` is the node the repair leaves trailing; nil when it is skipped.
    def build_finding(pub, history)
      reason = skip_reason(pub, history)
      Finding.new(
        publication_id: pub.id, element_type: pub.element_type, element_id: pub.element_id,
        state: pub.state, was: history.last, skip_reason: reason,
        now: reason.nil? ? trailing_after_repair(pub, history) : nil
      )
    end

    # Accepted has no next step to wait for: dropping the placeholder leaves the
    # accepted node itself trailing.
    def trailing_after_repair(pub, history)
      accepted?(pub) ? history[-2] : PLACEHOLDER[pub.state]
    end

    def skip_reason(pub, history)
      return "state #{pub.state} is outside the review workflow" unless REPAIRABLE_STATES.include?(pub.state)
      return 'trailing node is not a JSON object' unless history.last.is_a?(Hash)
      return 'trailing node records an action, not a placeholder' unless placeholder?(history.last)
      return 'no accepted node before the placeholder' if accepted?(pub) && !placeholder_follows_accept?(history)

      nil
    end

    def accepted?(pub)
      pub.state == Publication::STATE_ACCEPTED
    end

    def placeholder?(node)
      (node.keys - PLACEHOLDER_KEYS).empty?
    end

    # The node before must be the Accept itself: a curation entry also carries
    # the accepted state, and must not be left trailing in its place.
    def placeholder_follows_accept?(history)
      node = history[-2]
      node.is_a?(Hash) && node['action'] == 'accepted' && node['state'] == Publication::STATE_ACCEPTED
    end

    # Terminal-state mismatches are the bulk of the rows and are only cosmetic,
    # so they are summarised per reason instead of listed one by one.
    def report
      repairable, skipped = @findings.partition(&:repairable?)
      @out.puts "review history repair#{' [dry run]' if @dry_run}"
      @out.puts '  nothing to repair' if repairable.empty?
      repairable.each { |finding| @out.puts "  #{line(finding)}" }
      report_skipped(skipped)
      @out.puts format('  %<count>d %<verb>s, %<skipped>d skipped',
                       count: repairable.length, skipped: skipped.length,
                       verb: @dry_run ? 'repairable' : 'repaired')
    end

    def report_skipped(skipped)
      skipped.group_by(&:skip_reason).sort_by { |_reason, group| -group.length }.each do |reason, group|
        @out.puts format('  SKIP %<count>5d  %<reason>s', count: group.length, reason: reason)
      end
    end

    def line(finding)
      format('publication %<id>-7s %<type>-8s element %<element>-9s state %<state>-9s %<was>s -> %<now>s',
             id: finding.publication_id, type: finding.element_type, element: finding.element_id,
             state: finding.state, was: node_label(finding.was), now: node_label(finding.now))
    end

    def node_label(node)
      "#{node['action']}/#{node['state']}"
    end
  end
end
