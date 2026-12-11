# frozen_string_literal: true

# Recomputes reactions_samples.equivalent for reactions whose REFERENCE material is a Mixture.
#
# A mixture's own molecule is only a placeholder; its real molar mass lives on the reference
# component as relative_molecular_weight. Reactable#update_equivalent divided the reference's
# mass by the placeholder's molecular_weight, so every equivalent in such a reaction was stored
# off by (relative_molecular_weight / placeholder molecular_weight) -- the scheme showed the
# right yield before saving and a wrong one after (issue #428).
#
# The calculation is fixed, but rows written while it was wrong keep the wrong number until
# something re-saves a sample of that reaction (Sample's after_save :update_equivalent_for_reactions
# recalculates the whole reaction). This task does that deliberately instead of waiting.
#
# It delegates to Reactable#update_equivalent rather than reimplementing the arithmetic, so it
# stays correct as the calculation changes -- notably when #429 teaches convert_to_gram /
# convert_to_unit about mixtures, which will move mol/l amounts again. Re-run it then.
#
# Usage:
#   bundle exec rake reactions:fix_mixture_equivalents                    # dry run, prints the plan
#   bundle exec rake 'reactions:fix_mixture_equivalents[apply]'           # write the changes
#
#   USER_ID=1913            restrict to one user's reactions
#   REACTION_IDS=1,2,3      restrict to specific reactions
#   INCLUDE_PUBLISHED=true  also touch reactions that have a publication (refused by default)
#
# Idempotent: a second run reports nothing to do.
namespace :reactions do
  desc 'Recompute equivalents for reactions with a Mixture reference material (dry run unless [apply])'
  task :fix_mixture_equivalents, [:mode] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = MixtureEquivalentRepair::Reporter.new(apply: apply)
    MixtureEquivalentRepair::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module MixtureEquivalentRepair
  # The only types Sample#update_equivalent_for_reactions recalculates. Solvents and purification
  # solvents carry no equivalent and must not be given one here.
  MATERIAL_TYPES = %w[
    ReactionsProductSample ReactionsReactantSample ReactionsStartingMaterialSample
  ].freeze

  # Floats that differ only in the last bits are not a repair.
  EPSILON = 1e-9

  module_function

  # Reactions whose reference material is a mixture -- the only ones this bug could affect.
  def affected_reaction_ids
    ids = ReactionsSample.joins(:sample)
                         .where(reference: true, deleted_at: nil)
                         .where(samples: { sample_type: Sample::SAMPLE_TYPE_MIXTURE, deleted_at: nil })
                         .distinct.pluck(:reaction_id).compact

    ids &= ENV['REACTION_IDS'].split(',').map { |id| id.strip.to_i } if ENV['REACTION_IDS'].present?
    ids &= Reaction.where(created_by: ENV['USER_ID'].to_i).pluck(:id) if ENV['USER_ID'].present?
    ids.sort
  end

  def candidates(reaction_ids)
    ReactionsSample.where(reaction_id: reaction_ids, type: MATERIAL_TYPES, deleted_at: nil)
                   .order(:reaction_id, :id)
  end

  def publication_for(reaction_id)
    Publication.find_by(element_type: 'Reaction', element_id: reaction_id)
  end

  def changed?(before, after)
    return false if before.nil? && after.nil?
    return true if before.nil? || after.nil?

    (before - after).abs > EPSILON
  end

  # What update_equivalent WOULD write, without writing it: run the real model code inside a
  # savepoint and roll it back, then reload so no in-memory state survives the rollback.
  def projected_equivalent(record)
    after = nil
    ActiveRecord::Base.transaction(requires_new: true) do
      record.update_equivalent
      after = record.reload.equivalent
      raise ActiveRecord::Rollback
    end
    record.reload
    after
  end

  # Processes one row at a time so a single bad record cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
      @include_published = ENV['INCLUDE_PUBLISHED'].to_s.casecmp('true').zero?
    end

    def run
      reaction_ids = MixtureEquivalentRepair.affected_reaction_ids
      records = MixtureEquivalentRepair.candidates(reaction_ids)
      @reporter.scanned(reaction_ids.size, records.count)

      records.find_each do |record|
        process(record)
      rescue StandardError => e
        @reporter.failed(record, e)
      end
    end

    private

    def process(record)
      before = record.equivalent
      after = MixtureEquivalentRepair.projected_equivalent(record)
      return unless MixtureEquivalentRepair.changed?(before, after)

      publication = MixtureEquivalentRepair.publication_for(record.reaction_id)
      if publication && !@include_published
        return @reporter.skipped(record, "reaction is published (#{publication.state}) " \
                                         '- pass INCLUDE_PUBLISHED=true to include it')
      end

      @reporter.repairing(record, before, after, publication: publication)
      return unless @apply

      record.update_equivalent
    end
  end

  # Collects the plan and prints it. Kept separate so a dry run and a real run report identically.
  class Reporter
    def initialize(apply:)
      @apply = apply
      @repairs = []
      @skips = []
      @failures = []
      puts(@apply ? '== APPLYING repairs ==' : '== DRY RUN (pass [apply] to write) ==')
    end

    def scanned(reactions, rows)
      puts "Scanned #{rows} material row(s) in #{reactions} reaction(s) with a mixture reference."
      puts
    end

    def repairing(record, before, after, publication: nil)
      @repairs << { id: record.id, reaction_id: record.reaction_id }
      puts format(
        '  reaction %<reaction>-7d %<kind>-16s row %<row>-7d  %<before>-22s -> %<after>s',
        reaction: record.reaction_id, kind: record.type.sub('Reactions', ''),
        row: record.id, before: before.inspect, after: after.inspect
      )
      puts "    !! reaction is published (#{publication.state})" if publication
    end

    def skipped(record, reason)
      @skips << [record.id, reason]
    end

    def failed(record, error)
      @failures << [record.id, error.message]
      puts "  row #{record.id}  FAILED: #{error.message}"
    end

    def summary
      puts
      puts '-' * 72
      reactions = @repairs.pluck(:reaction_id).uniq.size
      puts "repaired: #{@repairs.size} row(s) across #{reactions} reaction(s)"
      puts "skipped : #{@skips.size}"
      @skips.group_by(&:last).each { |reason, rows| puts "          #{rows.size}x #{reason}" }
      puts "failed  : #{@failures.size}"
      puts '(dry run - nothing was written)' unless @apply
    end
  end
end
