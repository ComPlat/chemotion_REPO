# frozen_string_literal: true

# Removes the second publication of an analysis that was published twice.
#
# Each analysis should have exactly one publication. A batch of reactions submitted in April 2025
# has two for every product analysis, both completed and on the same DOI: one placed directly
# under the reaction's publication, and a later one under the product's publication.
# Repo::ReviewProcess#accept_new_sample created the second without checking for the first.
#
# The copy to keep is the one whose parent publication belongs to the element the analysis
# belongs to (the product sample); the copy hanging anywhere else is soft-deleted. The analysis
# itself, its datasets, its DOI and its concept are not touched.
#
# Usage:
#   bundle exec rake publications:remove_duplicate_analysis_publications           # dry run
#   bundle exec rake 'publications:remove_duplicate_analysis_publications[apply]'  # soft-delete
#
# An analysis is left alone, and reported, unless the case is unambiguous: exactly one copy in
# the right place, every other copy on the same DOI, under the same root, in the same state, and
# without children of its own. Every analysis involved is recorded in a tab-separated file under
# log/. Soft-deleted rows can be restored (Publication is paranoid); re-running finds nothing left to do.
namespace :publications do
  desc 'Soft-delete duplicate publications of analyses (dry run unless [apply])'
  task :remove_duplicate_analysis_publications, %i[mode] => :environment do |_task, args|
    DuplicateAnalysisPublications::Runner.new(apply: args[:mode].to_s.casecmp('apply').zero?).run
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module DuplicateAnalysisPublications
  class Runner
    COLUMNS = %w[analysis_id owner root_publication kept_publication removed_publications outcome detail].freeze

    def initialize(apply:, out: nil)
      @apply = apply
      @out_path = out
      @counts = Hash.new(0)
    end

    def run
      File.open(out_path, 'w') do |file|
        @file = file
        @file.puts(COLUMNS.join("\t"))
        groups = duplicate_groups
        say "mode: #{@apply ? 'APPLY' : 'DRY RUN'}   record: #{out_path}"
        say "analyses with more than one publication: #{groups.size}"
        groups.each_value { |pubs| process(pubs) }
      end
      say "done: #{@counts.map { |k, v| "#{k}=#{v}" }.join(' ')}"
      @counts
    end

    private

    # { analysis id => its live publications }
    def duplicate_groups
      ids = Publication.where(element_type: 'Container').group(:element_id).having('count(*) > 1')
                       .pluck(:element_id)
      Publication.where(element_type: 'Container', element_id: ids).order(:id).group_by(&:element_id)
    end

    def process(pubs)
      @owner = Container.find_by(id: pubs.first.element_id)&.root_element
      keep, remove = pubs.partition { |pub| pub.parent&.element == @owner }
      problem = check(keep, remove)
      return record(pubs, :skipped, problem) if problem
      return record(pubs, :would_remove, '', keep.first, remove) unless @apply

      remove!(keep.first, remove)
      record(pubs, :removed, '', keep.first, remove)
    rescue StandardError => e
      record(pubs, :failed, "#{e.class}: #{e.message}".squish.truncate(300))
    end

    def check(keep, remove)
      return 'analysis or its element is missing' if @owner.nil?
      return "#{keep.size} copies under the #{@owner.class.name.downcase}'s publication" unless keep.size == 1
      return 'copies differ in DOI, root or state' unless interchangeable?(keep + remove)

      'a copy to remove has child publications' if remove.any? { |pub| pub.children.exists? }
    end

    # Same DOI, same root, same state: removing one loses nothing the other does not have.
    # A completed copy next to a pending one is not for this task to pick between.
    def interchangeable?(copies)
      %i[doi_id root_id state].all? { |attr| copies.map(&attr).uniq.size == 1 }
    end

    def remove!(keep, remove)
      Publication.transaction do
        # Keep the concept the backfill may have given only to the removed copy.
        concept_id = remove.filter_map(&:concept_id).first
        keep.update!(concept_id: concept_id) if keep.concept_id.nil? && concept_id
        remove.each(&:destroy!)
      end
    end

    def record(pubs, outcome, detail, keep = nil, remove = [])
      @counts[outcome] += 1
      removed = remove.map(&:id).join(',')
      @file.puts([pubs.first.element_id, owner_label, root_label(pubs.first.root), keep&.id, removed,
                  outcome, detail].join("\t"))
      say "  analysis #{pubs.first.element_id} #{outcome}: keep #{keep&.id || '-'} " \
          "remove #{removed.presence || '-'} #{detail}"
    end

    def owner_label
      @owner && "#{@owner.class.name}:#{@owner.id}"
    end

    def root_label(root)
      root && "#{root.id} (#{root.element_type}:#{root.element_id})"
    end

    def out_path
      @out_path ||= Rails.root.join('log', "remove_duplicate_analysis_publications_#{@apply ? 'apply' : 'dryrun'}_" \
                                           "#{Time.current.strftime('%Y%m%d_%H%M%S')}.tsv").to_s
    end

    def say(msg)
      puts msg
    end
  end
end
