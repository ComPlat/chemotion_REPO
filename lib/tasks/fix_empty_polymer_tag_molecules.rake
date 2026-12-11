# frozen_string_literal: true

# Repairs molecules mis-created from molfiles that carry an EMPTY "> <PolymersList>" trailer.
#
# Between #2655 (2025-09-09) and #3004 (2026-04-08) the Ketcher save path appended
# KET_TAGS.polymerIdentifier unconditionally, so ordinary structures were stored with an empty
# PolymersList tag. Those molfiles are frozen in the DB and still arrive today through gate
# transfers and SDF/xlsx imports. The importers routed them down the polymer branch, where a
# newline prepended to the molfile shifted the MDL counts line off row 4; Open Babel then
# rejected the file ("Cannot read atom and bond count") and returned a blank inchikey, so the
# importer fell back to a synthetic molecule:
#
#   inchikey POLYMER_<sha256(molfile)>, is_partial true, sum_formular ""
#   molecular_weight / exact_molecular_weight / cano_smiles / inchistring / svg all unset
#
# This task recomputes each such molecule from its own molfile through the corrected path and,
# when a real structure comes back, moves its samples onto the correct molecule. Molecules whose
# molfile genuinely has no readable structure are left untouched - those are real polymers.
#
# Usage:
#   bundle exec rake molecules:fix_empty_polymer_tag           # dry run, prints the plan
#   bundle exec rake 'molecules:fix_empty_polymer_tag[apply]'  # write the changes
#
# Note: creating the replacement molecule performs a PubChem lookup, exactly as a normal import
# does, so the task needs outbound network access to fill iupac_name/names/cid.
namespace :molecules do
  desc 'Repair molecules mis-created from an empty > <PolymersList> tag (dry run unless [apply])'
  task :fix_empty_polymer_tag, [:mode] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = PolymerTagRepair::Reporter.new(apply: apply)
    PolymerTagRepair::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module PolymerTagRepair
  SYNTHETIC_PREFIX = 'POLYMER_'

  module_function

  # Recompute a molecule's true identity from its own stored molfile, through the same path the
  # fixed importers use.
  def babel_info_for(molfile)
    cleaned = Chemotion::MolfilePolymerSupport.clean_molfile_for_inchikey(molfile)
    return nil if cleaned.blank?

    Chemotion::OpenBabelService.molecule_info_from_molfile(
      Chemotion::MolfilePolymerSupport.normalize_for_open_babel(cleaned),
    )
  end

  def synthetic?(molecule)
    molecule.inchikey.to_s.start_with?(SYNTHETIC_PREFIX)
  end

  # Molecules that carry a real inchikey but were left flagged is_partial - either by a manual
  # patch of a POLYMER_ row or by the same import bug. A genuine partial molecule stores its
  # formula already CH3-reduced (Molecule#check_sum_formular) and its molfile has the R# group
  # substituted away, so comparing the stored formula against the formula recomputed from that
  # same molfile separates the two: equal means it was never really partial.
  def mis_flagged_partial?(molecule, info)
    return false if synthetic?(molecule)
    return false unless info[:inchikey] == molecule.inchikey
    return false if info[:is_partial]

    info[:formula].to_s == molecule.sum_formular.to_s
  end

  # Candidate set. Deliberately narrow: only synthetic POLYMER_* keys plus the mis-flagged
  # partials above. Genuine partial molecules are never touched.
  def candidates
    synthetic = Molecule.where('inchikey LIKE ?', "#{SYNTHETIC_PREFIX}%")
                        .select { |m| synthetic?(m) }
    partial = Molecule.where(is_partial: true).where.not('inchikey LIKE ?', "#{SYNTHETIC_PREFIX}%")
    (synthetic + partial.to_a).uniq(&:id).sort_by(&:id)
  end

  # Runs the repair for one molecule at a time so a single bad row cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
    end

    def run
      candidates = PolymerTagRepair.candidates
      @reporter.scanned(candidates.size)

      candidates.each do |molecule|
        process(molecule)
      rescue StandardError => e
        @reporter.failed(molecule, e)
      end
    end

    private

    def process(molecule)
      info = PolymerTagRepair.babel_info_for(molecule.molfile)
      # No readable structure: a real polymer, leave it alone.
      return @reporter.skipped(molecule, 'no readable structure - treated as a real polymer') if unreadable?(info)
      return @reporter.skipped(molecule, 'genuine partial molecule') unless repairable?(molecule, info)

      target, created = resolve_target(molecule, info)
      return @reporter.skipped(molecule, 'could not resolve a replacement molecule') if target.nil?
      return @reporter.skipped(molecule, 'already resolves to itself') if target.id == molecule.id

      samples = Sample.unscoped.where(molecule_id: molecule.id).to_a
      @reporter.repairing(molecule, target, samples, created: created)
      return unless @apply

      samples.each { |sample| move_sample(sample, target) }
      retire(molecule)
    end

    def unreadable?(info)
      info.nil? || info[:inchikey].blank?
    end

    def repairable?(molecule, info)
      PolymerTagRepair.synthetic?(molecule) || PolymerTagRepair.mis_flagged_partial?(molecule, info)
    end

    # Returns [molecule, created?]. find_or_create_by_molfile keys on
    # (inchikey, is_partial, sum_formular) - the same triple the fixed import path lands on - so
    # most rows resolve onto a molecule that already exists and the repair is a merge, not a new
    # record. A dry run must not write, so it stands in an unsaved instance for the report.
    def resolve_target(molecule, info)
      existing = Molecule.find_by(inchikey: info[:inchikey], is_partial: false, sum_formular: info[:formula])
      return [existing, false] if existing

      unless @apply
        preview = Molecule.new(
          inchikey: info[:inchikey],
          sum_formular: info[:formula],
          molecular_weight: info[:mol_wt],
          is_partial: false,
        )
        return [preview, true]
      end

      [Molecule.find_or_create_by_molfile(molecule.molfile), true]
    end

    # update_columns, not update!: these samples carry short labels, publication state and
    # reaction associations that must not be re-derived by Sample's before_save chain. Only the
    # molecule pointer is wrong. updated_at is bumped so caches and the UI pick the change up.
    def move_sample(sample, target)
      name = sample.molecule_name&.name
      molecule_name_id = nil

      if name.present?
        target.create_molecule_name_by_user(name, sample.created_by)
        molecule_name_id = target.molecule_names.find_by(name: name)&.id
      end

      # rubocop:disable Rails/SkipsModelValidations -- deliberate: see the comment above.
      sample.update_columns(
        molecule_id: target.id,
        molecule_name_id: molecule_name_id,
        updated_at: Time.current,
      )
      # rubocop:enable Rails/SkipsModelValidations
    end

    # Soft delete (acts_as_paranoid) so the row can be restored if a repair needs reverting.
    def retire(molecule)
      return if Sample.unscoped.exists?(molecule_id: molecule.id)

      molecule.molecule_names.destroy_all
      molecule.destroy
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

    def scanned(count)
      puts "Scanned #{count} candidate molecule(s)."
      puts
    end

    def repairing(molecule, target, samples, created: false)
      @repairs << { molecule: molecule, target: target, samples: samples, created: created }
      puts "molecule ##{molecule.id}  #{truncate(molecule.inchikey)}"
      puts "  #{describe(molecule)}"
      puts "  ->  molecule ##{created ? 'NEW' : target.id}  #{target.inchikey}"
      puts "      #{describe(target)}"
      puts "  samples (#{samples.size}): #{samples.map(&:id).join(', ')}"
      warn_published(samples)
      puts
    end

    def skipped(molecule, reason)
      @skips << [molecule.id, reason]
    end

    def failed(molecule, error)
      @failures << [molecule.id, error.message]
      puts "molecule ##{molecule.id}  FAILED: #{error.message}"
    end

    def summary
      puts '-' * 72
      puts "repaired: #{@repairs.size} molecule(s), #{@repairs.sum { |r| r[:samples].size }} sample(s)"
      puts "skipped : #{@skips.size}"
      @skips.group_by(&:last).each { |reason, rows| puts "          #{rows.size}x #{reason}" }
      puts "failed  : #{@failures.size}"
      puts '(dry run - nothing was written)' unless @apply
    end

    private

    def describe(molecule)
      "formula #{molecule.sum_formular.inspect} weight #{molecule.molecular_weight.inspect} " \
        "is_partial #{molecule.is_partial}"
    end

    # Repairing a sample that is already under review or published is legitimate - the molecule it
    # points at is wrong - but it must not happen unnoticed.
    def warn_published(samples)
      states = samples.filter_map do |sample|
        publication = Publication.find_by(element_type: 'Sample', element_id: sample.id)
        "#{sample.id}:#{publication.state}" if publication
      end
      puts "  !! published samples touched: #{states.join(', ')}" if states.any?
    end

    def truncate(str, limit = 34)
      str.to_s.length > limit ? "#{str[0, limit]}..." : str.to_s
    end
  end
end
