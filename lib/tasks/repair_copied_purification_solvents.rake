# frozen_string_literal: true

# Repairs reactions damaged by copying a reaction that had purification solvents.
#
# Until Reaction#buildCopy copied the purification solvents, a copied reaction still held its
# original's sample objects and saved them as existing materials. What the save then did depended
# on how Usecases::Reactions::UpdateMaterials#associate_sample_with_reaction looked up the row:
#
#   * by sample only (2018 to mid-2025, and again from 3.0.0): the copy took over the original's
#     rows, and the original lost its purification solvents -- "moved";
#   * by reaction and sample (the REPO versioning change, mid-2025 until 3.0.0): the copy got a
#     second row on the same sample, so both reactions share one sample -- "linked".
#
# A copy is recognised by reactions.origin, matched on id AND short_label: an imported reaction
# carries the source ELN's id there. Its purification rows are suspect when their sample is older
# than the copy itself, because every material a copy gets is created when the copy is saved.
#
# Both repairs use Sample#create_subsample, which is what dropping the sample onto the reaction
# does:
#
#   * split   -- a linked copy gets its own sub-sample; the original keeps the shared one. Only
#                the original's listing makes a copy linked: a sample shared with any other
#                reaction (a later copy of the copy, a version) still leaves the original short;
#   * restore -- an original that lost a sample gets a sub-sample of it back in a new row. The
#                copy keeps what it has. A soft-deleted source still carries its values.
#
# Usage:
#   bundle exec rake reactions:repair_copied_purification_solvents                  # dry run
#   bundle exec rake 'reactions:repair_copied_purification_solvents[apply]'         # write
#   bundle exec rake 'reactions:repair_copied_purification_solvents[apply,/path/to/record.tsv]'
#
#   REPAIR_REACTION_IDS=1,2,3   restrict to these reactions (copy or original)
#   REPAIR_USER_ID=1913         restrict to reactions this user created
#
# A reaction that is a publication's element is never changed. When a published reaction lost its
# solvents to a copy, the fix is to hand the published samples back, which needs a curator: a
# fresh sub-sample would be neither tagged nor published.
#
# Every candidate -- repaired, skipped or failed -- is recorded in a tab-separated file under
# log/, or wherever the second argument points, with the ids needed to undo a repair. Idempotent:
# a second run repairs nothing, even after a restored sample was removed again.
namespace :reactions do
  desc 'Split shared / restore lost purification solvents of copied reactions (dry run unless [apply])'
  task :repair_copied_purification_solvents, %i[mode out] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = PurificationSolventCopyRepair::Reporter.new(apply: apply, out: args[:out].presence)
    PurificationSolventCopyRepair::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module PurificationSolventCopyRepair
  ROW_TYPE = 'ReactionsPurificationSolventSample'

  # A copy's own samples are created a moment after the copy itself.
  TOLERANCE = 1.minute

  # Soft-deleted rows, samples and copies are included: a copy that took the original's rows and
  # then lost or dropped them is still the evidence that the original is missing something.
  # The CASE keeps the cast off non-numeric origin ids -- the planner may join before filtering.
  # A reaction version is excluded: it is a dup (origin and all) that links to the published
  # samples on purpose, which would otherwise look exactly like a linked copy.
  CANDIDATES_SQL = <<~SQL.squish
    SELECT rs.id
    FROM reactions c
    JOIN reactions o
      ON o.id = CASE WHEN c.origin->>'id' ~ '^[0-9]{1,9}$' THEN (c.origin->>'id')::int END
     AND o.short_label = c.origin->>'short_label'
    JOIN reactions_samples rs ON rs.reaction_id = c.id AND rs.type = '#{ROW_TYPE}'
    JOIN samples s ON s.id = rs.sample_id
    WHERE s.created_at < c.created_at - interval '#{TOLERANCE.to_i} seconds'
      AND NOT EXISTS (
        SELECT 1 FROM element_tags et
        WHERE et.taggable_type = 'Reaction' AND et.taggable_id = c.id
          AND jsonb_exists(et.taggable_data, 'previous_version')
      )
    ORDER BY c.id, rs.id
  SQL

  Candidate = Struct.new(:row, :copy, :origin, :sample, keyword_init: true)

  module_function

  def candidates
    ids = ActiveRecord::Base.connection.select_values(CANDIDATES_SQL)
    all = ReactionsSample.unscoped.where(id: ids).order(:reaction_id, :id).map do |row|
      copy = Reaction.unscoped.find(row.reaction_id)
      Candidate.new(row: row, copy: copy, origin: Reaction.unscoped.find(copy.origin['id']),
                    sample: Sample.unscoped.find(row.sample_id))
    end
    all.select { |candidate| in_scope?(candidate) }
  end

  def in_scope?(candidate)
    reactions = [candidate.copy, candidate.origin]
    if ENV['REPAIR_REACTION_IDS'].present?
      wanted = ENV['REPAIR_REACTION_IDS'].split(',').map { |id| id.strip.to_i }
      return false unless reactions.any? { |reaction| wanted.include?(reaction.id) }
    end
    return true if ENV['REPAIR_USER_ID'].blank?

    reactions.any? { |reaction| reaction.created_by == ENV['REPAIR_USER_ID'].to_i }
  end

  # Decided for every candidate before anything is written: a split changes who else lists the
  # sample, and the next candidate in the same copy chain must be judged on the state as found.
  def decide(candidate)
    row, copy, origin, sample = candidate.to_h.values_at(:row, :copy, :origin, :sample)
    if lists?(origin, sample)
      return [:split, copy] if row.deleted_at.nil? && copy.deleted_at.nil?

      return [:skip, 'the original still lists this sample']
    end
    reason = restore_blocker(origin, sample)
    reason ? [:skip, reason] : [:restore, origin]
  end

  # Why an original that no longer lists the sample should not get a sub-sample of it back.
  # A deleted row of the original on the sample means the two were linked and someone removed it --
  # in the original or in the copy, which destroyed the shared sample and both rows alike.
  def restore_blocker(origin, sample)
    return 'the original reaction is deleted' if origin.deleted_at
    return 'linked sample removed since - check by hand' if lists?(origin, sample, rows: ReactionsSample.unscoped)
    if sample.created_at < origin.created_at - TOLERANCE
      return 'sample is older than the original too - inherited along a copy chain, check by hand'
    end
    return 'the original has had a sub-sample of it - restored before?' if listed_child?(origin, sample)

    'the original already has a purification solvent of this molecule' if molecule_listed?(origin, sample)
  end

  def lists?(reaction, sample, rows: ReactionsSample)
    rows.exists?(reaction_id: reaction.id, sample_id: sample.id)
  end

  # Deleted rows and sub-samples count: a restore the user has since removed stays removed.
  def listed_child?(reaction, sample)
    ReactionsSample.unscoped.exists?(reaction_id: reaction.id,
                                     sample_id: sample.children.with_deleted.select(:id))
  end

  def molecule_listed?(reaction, sample)
    reaction.purification_solvents.exists?(molecule_id: sample.molecule_id)
  end

  def published?(reaction)
    Publication.exists?(element_type: 'Reaction', element_id: reaction.id)
  end

  # What dropping `sample` onto `reaction` creates. A soft-deleted source would hand its
  # deleted_at on through Sample#create_subsample's dup, so it is cleared on the in-memory
  # object only -- the source itself stays deleted.
  def subsample_for(reaction, sample)
    raise "reaction #{reaction.id} has no creator" unless reaction.creator

    sample.deleted_at = nil
    sample.create_subsample(reaction.creator, reaction.collection_ids, true, 'reaction')
  end

  def split!(candidate)
    ActiveRecord::Base.transaction do
      subsample = subsample_for(candidate.copy, candidate.sample)
      candidate.row.update!(sample_id: subsample.id)
      subsample
    end
  end

  def restore!(candidate)
    origin = candidate.origin
    ActiveRecord::Base.transaction do
      subsample = subsample_for(origin, candidate.sample)
      position = (origin.reactions_purification_solvent_samples.maximum(:position) || -1) + 1
      attributes = candidate.row.attributes.except(
        'id', 'reaction_id', 'sample_id', 'deleted_at', 'created_at', 'updated_at', 'log_data'
      )
      ReactionsSample.create!(attributes.merge('reaction_id' => origin.id, 'sample_id' => subsample.id,
                                               'position' => position))
      subsample
    end
  end

  # log/ rather than tmp/: this records a change to users' data and should outlive a deploy. The
  # mode is in the name so a dry run's file cannot be mistaken for the record of a real one.
  def default_out_path(apply)
    name = "purification_solvent_repair_#{apply ? 'apply' : 'dryrun'}_#{Time.current.strftime('%Y%m%d-%H%M%S')}.tsv"
    Rails.root.join('log', name)
  end

  # Walks the plan one candidate at a time so a single bad row cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
    end

    def run
      candidates = PurificationSolventCopyRepair.candidates
      @reporter.scanned(candidates.size)
      plan = candidates.map { |candidate| [candidate, *PurificationSolventCopyRepair.decide(candidate)] }

      restored = Set.new
      plan.each do |candidate, action, detail|
        if action == :restore && !restored.add?([detail.id, candidate.sample.id])
          next @reporter.skipped(candidate, "already restored to reaction #{detail.id} in this run")
        end

        process(candidate, action, detail)
      rescue StandardError => e
        @reporter.failed(candidate, e)
      end
    end

    private

    def process(candidate, action, detail)
      return @reporter.skipped(candidate, detail) if action == :skip
      if PurificationSolventCopyRepair.published?(detail)
        return @reporter.skipped(candidate, "reaction #{detail.id} is published - needs a curator")
      end

      subsample = PurificationSolventCopyRepair.public_send(:"#{action}!", candidate) if @apply
      @reporter.repaired(candidate, action, detail, subsample)
    end
  end

  # Collects the plan, prints it, and records every candidate in a tab-separated file. A dry run
  # and a real run report identically, so the dry run's record is a review copy of the apply.
  # Rows are flushed as they happen: an interrupted run still says what it had written.
  class Reporter
    COLUMNS = %w[
      action copy_id origin_id row_id source_sample_id changed_reaction_id new_sample_id note
    ].freeze
    FILTERS = %w[REPAIR_REACTION_IDS REPAIR_USER_ID].freeze

    def initialize(apply:, out: nil)
      @apply = apply
      @counts = Hash.new(0)
      @skips = Hash.new(0)
      @path = Pathname.new(out || PurificationSolventCopyRepair.default_out_path(apply))
      FileUtils.mkdir_p(@path.dirname)
      @record = File.open(@path, 'w')
      @record.puts(COLUMNS.join("\t"))
      puts(@apply ? '== APPLYING repairs ==' : '== DRY RUN (pass [apply] to write) ==')
      puts "Recording every candidate in #{@path}"
      FILTERS.each { |name| puts "Filter #{name}=#{ENV.fetch(name)}" if ENV[name].present? }
      puts
    end

    def scanned(count)
      puts "Found #{count} purification row(s) in copied reactions whose sample predates the copy."
      puts
    end

    def repaired(candidate, action, reaction, subsample)
      @counts[action] += 1
      verb = @apply ? action.to_s : "would-#{action}"
      target = action == :split ? 'give copy' : 'give original'
      puts format('  %<verb>-14s %<target>-13s %<reaction>-7d sample %<sample>-7d (copy %<copy>d of %<origin>d)%<new>s',
                  verb: verb, target: target, reaction: reaction.id, sample: candidate.sample.id,
                  copy: candidate.copy.id, origin: candidate.origin.id,
                  new: subsample ? " -> new sample #{subsample.id}" : '')
      record(verb, candidate, reaction.id, subsample&.id)
    end

    def skipped(candidate, reason)
      @skips[reason] += 1
      record('skipped', candidate, nil, nil, reason)
    end

    def failed(candidate, error)
      @counts[:failed] += 1
      puts "  row #{candidate.row.id}  FAILED: #{error.message}"
      record('failed', candidate, nil, nil, error.message)
    end

    def summary
      @record.close
      puts
      puts '-' * 72
      puts "split   : #{@counts[:split]} copied reaction row(s) given their own sample"
      puts "restore : #{@counts[:restore]} sample(s) given back to their original reaction"
      puts "skipped : #{@skips.values.sum}"
      @skips.each { |reason, count| puts "          #{count}x #{reason}" }
      puts "failed  : #{@counts[:failed]}"
      puts '(dry run - nothing was written)' unless @apply
      puts "record  : #{@path}"
    end

    private

    def record(action, candidate, changed_reaction_id, new_sample_id, note = nil)
      @record.puts([action, candidate.copy.id, candidate.origin.id, candidate.row.id, candidate.sample.id,
                    changed_reaction_id, new_sample_id, note].map { |value| value.to_s.tr("\t\n", '  ') }.join("\t"))
      @record.flush
    end
  end
end
