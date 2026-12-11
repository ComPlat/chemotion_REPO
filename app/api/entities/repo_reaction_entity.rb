module Entities
  class RepoReactionEntity < Grape::Entity
    expose :id, documentation: { type: "Integer", desc: "Reaction's unique id"}
    expose :name, :short_label, :description, :reaction_svg_file,
    :rinchi_long_key, :rinchi_short_key, :rinchi_string
    expose :rinchi_web_key, if: -> (obj, opts) { obj.respond_to? :rinchi_web_key}
    # the review is for the reviewers, the submitters and their group leaders
    # (Publication#review_visible_to?), its curation data for the reviewers alone
    # (Publication#serializable_hash); with review_history_only, the submitter's view, only
    # the history is left
    expose :publication do |obj, opts|
      pub = obj.publication
      next if pub.nil?

      user = opts[:current_user]
      hash = pub.serializable_hash(review_for: user&.id, without_review: !pub.review_visible_to?(user))
      hash['review'] = hash['review'].slice('history') if opts[:review_history_only] && hash['review'].is_a?(Hash)
      hash
    end
    # expose :analysis_samples_reactions, if: -> (obj, opts) { obj.respond_to? :analysis_samples_reactions}
    expose :container, using: Entities::ContainerEntity
    expose :products, using: Entities::SampleEntity
    expose :doi, using: Entities::DoiEntity
    expose :status, if: -> (obj, opts) { obj.respond_to? :status}
    expose :tlc_description, if: -> (obj, opts) { obj.respond_to? :tlc_description}
    expose :tlc_solvents, if: -> (obj, opts) { obj.respond_to? :tlc_solvents}
    expose :temperature, if: -> (obj, opts) { obj.respond_to? :temperature}
    expose :timestamp_start, if: -> (obj, opts) { obj.respond_to? :timestamp_start}
    expose :timestamp_stop, if: -> (obj, opts) { obj.respond_to? :timestamp_stop}
    expose :observation, if: -> (obj, opts) { obj.respond_to? :observation}
    expose :rf_value, if: -> (obj, opts) { obj.respond_to? :rf_value}
    expose :embargo, if: -> (obj, opts) { obj.respond_to? :embargo}
    expose :duration

    private

    # A scheme-only reaction's reserved DOI is never registered (Publication#public_doi).
    def doi
      object.doi unless object.publication&.scheme_only
    end

    def publication
      object.publication&.public_record
    end
  end
end
