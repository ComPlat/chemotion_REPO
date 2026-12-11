# frozen_string_literal: true

# Removes the chemical-inventory fields from repository copies of samples.
#
# The chemical inventory is the submitter's own bookkeeping: `xref->>'inventory_label'` is a
# running number handed out by an inventory collection they own, and `inventory_sample` is the
# flag that puts an Inventory tab on the sample. Neither means anything once the sample has been
# copied into the repository, and until Repo::SubmissionApis.strip_inventory_fields both rode
# along on the `sample.dup` in Repo::Submission#duplicate_sample and
# Repo::VersionHandler.create_new_samples_version. This task cleans up the copies submitted
# before that fix; it is idempotent, so re-running it is a no-op.
#
# Usage:
#   bundle exec rake publications:strip_inventory_fields              # dry run, prints the plan
#   bundle exec rake 'publications:strip_inventory_fields[apply]'     # write the changes
#   bundle exec rake 'publications:strip_inventory_fields[apply,/path/to/record.txt]'
#
# Every sample the run involved -- cleaned, skipped or failed -- is recorded in a tab-separated
# file under log/, or wherever the second argument points. The record carries the values as they
# were before the write, so it doubles as what you would need to put any of them back.
#
# Only the repository's own copies are touched. The submitter's original keeps its label and its
# flag -- it is still a real inventory item in their collection.
namespace :publications do
  desc 'Strip inventory_label/inventory_sample from repository sample copies (dry run unless [apply])'
  task :strip_inventory_fields, %i[mode out] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = PublicationInventoryCleanup::Reporter.new(apply: apply, out: args[:out].presence)
    PublicationInventoryCleanup::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module PublicationInventoryCleanup
  INVENTORY_LABEL = 'inventory_label'

  # `jsonb_exists(xref, '...')` rather than the `xref ? '...'` operator: a bare `?` inside a
  # where fragment is the bind placeholder Rails substitutes on, and this one sits next to other
  # conditions that do bind.
  DIRTY = "samples.inventory_sample = TRUE OR jsonb_exists(samples.xref, '#{INVENTORY_LABEL}')"

  module_function

  # Every sample the repository owns a copy of:
  #
  #   * anything with a Publication of its own (`element_id`, never `original_element_id` -- that
  #     one points back at the submitter's original, which must keep its inventory), in any
  #     state: pending and reviewed copies become public later, so they need cleaning too;
  #   * new-version working copies, which carry a `previous_version` tag and live in the "New
  #     Versions" collection until they are submitted. VersionHandler moves that very record into
  #     the review collections instead of duplicating it, so a dirty one would publish as-is.
  #
  # `unscoped` to see soft-deleted rows as well -- acts_as_paranoid would otherwise hide a copy
  # that could still be restored, label and all.
  def candidates
    Sample.unscoped.where(id: publication_element_ids | pending_version_ids).where(DIRTY).order(:id)
  end

  # log/ rather than tmp/: this is the record of a change made to published data, and it should
  # outlive a deploy. The mode is in the name so a dry run's file cannot be mistaken for the
  # record of a real one.
  def default_out_path(apply)
    name = "inventory_cleanup_#{apply ? 'apply' : 'dryrun'}_#{Time.current.strftime('%Y%m%d-%H%M%S')}.txt"
    Rails.root.join('log', name)
  end

  def publication_element_ids
    Publication.where(element_type: 'Sample').pluck(:element_id).uniq
  end

  def pending_version_ids
    ElementTag.where(taggable_type: 'Sample')
              .where("jsonb_exists(taggable_data, 'previous_version')")
              .pluck(:taggable_id).uniq
  end

  # The collections a sample sits in decide whether the repository really owns it. Every
  # publication collection -- Pending Publications, Element To Review, Reviewing, Reviewed,
  # Published Elements, New Versions and each embargo bundle -- belongs to the chemotion system
  # user. A sample that is also filed in someone's own collection is not a repository copy, and
  # this task must not edit a working sample.
  def foreign_collection_owners(sample_id, system_user_id)
    Collection.unscoped
              .joins('INNER JOIN collections_samples cs ON cs.collection_id = collections.id')
              .where(cs: { sample_id: sample_id, deleted_at: nil })
              .where.not(user_id: system_user_id)
              .distinct
              .pluck(:user_id)
  end

  # Walks the candidates one at a time so a single bad row cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
      @system_user_id = User.chemotion_user&.id
    end

    def run
      return @reporter.no_system_user if @system_user_id.nil?

      candidates = PublicationInventoryCleanup.candidates.to_a
      @reporter.scanned(candidates.size)

      candidates.each do |sample|
        process(sample)
      rescue StandardError => e
        @reporter.failed(sample, e)
      end
    end

    private

    def process(sample)
      foreign = PublicationInventoryCleanup.foreign_collection_owners(sample.id, @system_user_id)
      return @reporter.skipped(sample, "also filed in a user collection (owners #{foreign.join(', ')})") if foreign.any?

      @reporter.cleaning(sample)
      return unless @apply

      strip(sample)
    end

    # update_columns, not update!: a published sample carries a short label, an SVG, a molecule
    # and reaction associations that Sample's before_save chain would re-derive, and re-running
    # that over completed publications is exactly what this task must not do. Only these two
    # fields are wrong.
    #
    # updated_at is bumped so the row does not silently disagree with its own timestamp. The
    # write still goes through the logidze trigger, so the change is recorded in log_data and
    # stays auditable; the rdkit trigger only fires when molfile changes, which it does not here.
    def strip(sample)
      # rubocop:disable Rails/SkipsModelValidations -- deliberate: see the comment above.
      sample.update_columns(
        xref: (sample.xref || {}).except(PublicationInventoryCleanup::INVENTORY_LABEL),
        inventory_sample: false,
        updated_at: Time.current,
      )
      # rubocop:enable Rails/SkipsModelValidations
    end
  end

  # Collects the plan, prints it, and records every sample the run involved in a tab-separated
  # file. Kept separate so a dry run and a real run report identically -- the dry run's record is
  # a review copy of exactly what an apply would do.
  #
  # Rows are flushed as they happen rather than written at the end: if a run is interrupted
  # halfway through, the record still says which samples had already been written.
  class Reporter
    COLUMNS = %w[
      action sample_id short_label publication_id publication_state original_sample_id
      inventory_label inventory_sample note
    ].freeze

    ABSENT = '-'
    NULL = '(null)'
    EMPTY = '(empty)'

    def initialize(apply:, out: nil)
      @apply = apply
      @cleaned = []
      @skips = []
      @failures = []
      @path = Pathname.new(out || PublicationInventoryCleanup.default_out_path(apply))
      open_record
      puts(@apply ? '== APPLYING cleanup ==' : '== DRY RUN (pass [apply] to write) ==')
      puts "Recording every sample involved in #{@path}"
      puts
    end

    def no_system_user
      puts "No system user for SYS_EMAIL #{ENV.fetch('SYS_EMAIL', nil).inspect} - cannot tell a"
      puts 'repository copy from a working sample. Nothing scanned.'
      @record.puts("# no system user for SYS_EMAIL #{ENV.fetch('SYS_EMAIL', nil).inspect} - nothing scanned")
      @record.flush
    end

    def scanned(count)
      puts "Scanned #{count} repository sample cop#{count == 1 ? 'y' : 'ies'} carrying inventory data."
      puts
    end

    # Keys on presence, not on the value: Sample#create_subsample nils the label out rather than
    # deleting the key, so plenty of these copies carry {"inventory_label": null}. The key itself
    # is still what has to go -- it is what `xref ? 'inventory_label'` and the frontend getter
    # both look at.
    def cleaning(sample)
      @cleaned << sample
      xref = sample.xref.to_h
      puts "sample ##{sample.id}  #{sample.short_label}  (#{describe_publication(sample)})"
      if xref.key?(PublicationInventoryCleanup::INVENTORY_LABEL)
        puts "  inventory_label  #{xref[PublicationInventoryCleanup::INVENTORY_LABEL].inspect} -> removed"
      end
      puts '  inventory_sample true -> false' if sample.inventory_sample
      record(@apply ? 'cleaned' : 'would-clean', sample, chemical_note(sample))
    end

    def skipped(sample, reason)
      @skips << [sample.id, reason]
      puts "sample ##{sample.id}  SKIPPED: #{reason}"
      record('skipped', sample, reason)
    end

    def failed(sample, error)
      @failures << [sample.id, error.message]
      puts "sample ##{sample.id}  FAILED: #{error.message}"
      record('failed', sample, error.message)
    end

    def summary
      puts '-' * 72
      puts "cleaned : #{@cleaned.size} sample(s)"
      @cleaned.group_by { |s| describe_publication(s) }.each { |state, rows| puts "          #{rows.size}x #{state}" }
      puts "skipped : #{@skips.size}"
      puts "failed  : #{@failures.size}"
      puts '(dry run - nothing was written)' unless @apply
      close_record
      puts "record  : #{@path}"
    end

    private

    def open_record
      FileUtils.mkdir_p(@path.dirname)
      @record = @path.open('w')
      @record.puts("# publications:strip_inventory_fields - #{@apply ? 'APPLY' : 'DRY RUN'}")
      @record.puts("# #{Time.current.iso8601}  database #{ActiveRecord::Base.connection_db_config.database}")
      @record.puts('# values are as they were BEFORE the write')
      @record.puts(COLUMNS.join("\t"))
      @record.flush
    end

    def close_record
      @record.puts("# cleaned #{@cleaned.size}, skipped #{@skips.size}, failed #{@failures.size}")
      @record.close
    end

    # One line per sample, carrying enough to audit the run or undo a single row by hand.
    def record(action, sample, note)
      publication = publication_for(sample)
      @record.puts([
        action,
        sample.id,
        sample.short_label,
        publication&.id,
        publication&.state,
        publication&.original_element_id,
        label_for(sample),
        sample.inventory_sample,
        note,
      ].map { |value| value.nil? ? ABSENT : value.to_s.tr("\t\n", ' ') }.join("\t"))
      @record.flush
    end

    # An absent key, a key holding JSON null and a key holding "" all end up removed, but they
    # are different states and a column that rendered all three as blank would blur them.
    def label_for(sample)
      xref = sample.xref.to_h
      return ABSENT unless xref.key?(PublicationInventoryCleanup::INVENTORY_LABEL)

      value = xref[PublicationInventoryCleanup::INVENTORY_LABEL]
      return NULL if value.nil?

      value.to_s.empty? ? EMPTY : value
    end

    def publication_for(sample)
      @publications ||= {}
      @publications[sample.id] ||= Publication.find_by(element_type: 'Sample', element_id: sample.id)
    end

    def describe_publication(sample)
      publication = publication_for(sample)
      publication ? "publication #{publication.state}" : 'unsubmitted new version'
    end

    # A submission never duplicates the `chemicals` row that holds the rest of the inventory
    # data, so there should be none here. Report rather than delete if that turns out to be
    # wrong somewhere: removing inventory records is not this task's job.
    def chemical_note(sample)
      return nil unless Chemical.unscoped.exists?(sample_id: sample.id)

      puts '  !! this copy also has a chemicals row - review it by hand, not touched here'
      'has a chemicals row - review by hand'
    end
  end
end
