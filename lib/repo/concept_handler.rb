# frozen_string_literal: true

module Repo
  # Gives every publication made before versioning a concept, so it can be versioned and its
  # concept DOI minted (rake publications:mint_concept_dois). Run it through
  # `rake publications:init_concept`.
  #
  # Each root publication is processed in its own transaction: a failure rolls back the concepts
  # created for that root, is logged, and the run moves on. A publication that already has a
  # concept is skipped, so re-running only picks up what is still missing.
  class ConceptHandler
    NO_STATES = %w[withdrawn deleted retracted declined].freeze

    def self.init_concept(log_path: default_log_path)
      raise 'REPO_VERSIONING is not true: concepts are not in use.' unless ENV['REPO_VERSIONING'] == 'true'

      summary = Hash.new(0)
      File.open(log_path, 'a') do |log_file|
        root_publications = Publication.includes(:doi)
                                       .where(ancestry: '/')
                                       .where.not(state: NO_STATES)
                                       .where.not(element_type: 'Collection')
        root_publications.find_each(batch_size: 100) do |root|
          process_root(root, log_file, summary)
        end
        log_file.write("----- summary: #{summary.map { |k, v| "#{k}=#{v}" }.join(' ')}\n")
      end
      summary
    end

    def self.default_log_path
      Rails.root.join('log', "init_concept_#{Time.current.strftime('%Y%m%d_%H%M%S')}.log").to_s
    end

    def self.process_root(root, log_file, summary)
      log_file.write("----- root type:#{root.element_type}, id:#{root.element_id} \n")
      pending = ([root] + root.descendants.includes(:doi)).select do |pub|
        pub.concept_id.blank? && NO_STATES.exclude?(pub.state)
      end
      assign_concepts(pending, log_file, summary) if pending.any?
      summary[:roots_done] += 1
    rescue StandardError => e
      # The transaction has rolled back the concepts of this root; a re-run retries it.
      summary[:roots_failed] += 1
      log_file.write("ERROR root publication #{root.id}: #{e.class}: #{e.message}\n" \
                     "#{e.backtrace&.first(5)&.join("\n")}\n")
    end

    def self.assign_concepts(publications, log_file, summary)
      assigned = ActiveRecord::Base.transaction(requires_new: true) do
        elements_by_pub_id = preload_elements(publications)
        concept_ids = publications.to_h do |pub|
          [pub.id, concept_for(pub, elements_by_pub_id[pub.id], log_file)&.id]
        end.compact
        update_concept_ids(concept_ids, log_file)
        concept_ids.size
      end
      summary[:assigned] += assigned
      summary[:skipped] += publications.size - assigned
    end

    def self.concept_for(pub, element, log_file)
      doi = pub.doi
      if doi.nil? || element.nil?
        log_file.write("Error....doi.nil?:#{doi&.id}, element.nil?:#{element&.id} \n")
        return
      end
      if doi.doiable != element
        log_file.write("doi.doiable does not match, element.id:#{element.id}, doi.id:#{doi.id}, " \
                       "doiable:#{doi.doiable} \n")
        return
      end

      process_publication_by_type(pub, element, doi, log_file)
    end

    def self.preload_elements(publications)
      # Logic to efficiently load all elements for the publications
      element_ids_by_type = publications.group_by(&:element_type).transform_values do |pubs|
        pubs.map(&:element_id)
      end

      elements_by_pub_id = {}
      element_ids_by_type.each do |type, ids|
        klass = type.constantize
        klass.where(id: ids).find_each do |element|
          pub = publications.find { |p| p.element_type == type && p.element_id == element.id }
          elements_by_pub_id[pub.id] = element if pub
        end
      end

      elements_by_pub_id
    end

    def self.process_publication_by_type(pub, element, doi, log_file)
      case pub.element_type
      when 'Container'
        process_container(element, doi, log_file)
      when 'Sample', 'Reaction'
        process_sample_or_reaction(pub, element, doi, log_file)
      end
    end

    def self.process_container(element, doi, log_file)
      previous_version = element.extended_metadata&.dig('previous_version_id')
      return find_or_create_concept(doi) if previous_version.nil?

      previous = Publication.find_by(element_type: 'Container', element_id: previous_version)
      join_previous_concept(doi, previous, log_file)
    end

    def self.process_sample_or_reaction(pub, element, doi, log_file)
      previous_version = element.tag&.taggable_data&.dig('previous_version', 'id')
      return find_or_create_concept(doi) if previous_version.nil?

      previous = Publication.find_by(element_type: pub.element_type, element_id: previous_version)
      join_previous_concept(doi, previous, log_file)
    end

    # A version joins the concept of the version before it. A previous version that is still to
    # get its concept (in this run or a later one, if its root failed) leaves this one unassigned
    # for now; one that never will -- unpublished, or out of review -- lets it start a concept.
    def self.join_previous_concept(doi, previous, log_file)
      if (concept = previous&.concept)
        concept.update_for_doi!(doi)
        return concept
      end
      if previous && NO_STATES.exclude?(previous.state)
        log_file.write("skipped #{doi.suffix}: previous version's publication #{previous.id} has no concept yet\n")
        return
      end
      log_file.write("#{doi.suffix}: previous version has no publication to join, starting a concept\n")
      find_or_create_concept(doi)
    end

    # Two publications can share one DOI; they then share its concept rather than getting two
    # concepts on the same concept DOI. Nothing deletes concepts, so a soft-deleted one on that
    # DOI is a stray to bring back, not a reason to create a second concept on the same DOI.
    def self.find_or_create_concept(doi)
      concept = Concept.with_deleted.joins(:doi).find_by(dois: { suffix: "#{doi.suffix}/concept" })
      return Concept.create_for_doi!(doi) if concept.nil?

      concept.restore if concept.deleted?
      concept
    end

    # concept_ids: { publication id => concept id }
    def self.update_concept_ids(concept_ids, log_file)
      return if concept_ids.empty?

      log_file.write("Updating concept_ids for #{concept_ids.size} publications\n")

      # Use bulk update to minimize database calls
      concept_ids.each_slice(100) do |updates|
        pub_ids = updates.map(&:first)

        case_statement = "concept_id = CASE #{updates.map do |id, concept_id|
                                                "WHEN id = #{id} THEN #{concept_id}"
                                              end.join(' ')} END"
        Publication.where(id: pub_ids).update_all(case_statement)
      end
    end
  end
end
