# frozen_string_literal: true

# Restores the mixture components that submissions dropped from published copies.
#
# `sample.dup` copies the samples row alone, so Repo::Submission#duplicate_sample published a
# mixture with no components at all. A mixture's real molar mass lives on its components as
# relative_molecular_weight -- the sample's own molecule is only a placeholder -- so the
# repository copy falls back to that placeholder weight and shows equivalents off by
# relative_molecular_weight / molecular_weight. The copy path is fixed; copies already published
# still carry none, and nothing will ever put them back on its own.
#
# Resolving a published copy back to the sample it came from:
#   Sample publication   -- publication.original_element IS the private sample.
#   Reaction publication -- publication.original_element is the private reaction, and the copy's
#                           reactions_samples row matches the original's by (type, position);
#                           a submission copies the scheme wholesale, so the layout is identical.
# Either way the match is then cross-checked against the original's own tag['public_sample'],
# which the submission wrote pointing at the copy. A write happens only when both agree, so a
# reshuffled scheme cannot put one sample's components onto another's.
#
# Usage:
#   bundle exec rake publications:backfill_mixture_components             # dry run, prints the plan
#   bundle exec rake 'publications:backfill_mixture_components[apply]'    # write the components
#
#   USER_ID=1913             restrict to one user's publications (published_by)
#   PUBLICATION_IDS=1,2,3    restrict to specific publications
#   INCLUDE_COMPLETED=true   also touch completed publications (refused by default)
#
# Idempotent: a copy that already has its components is never visited twice.
#
# Run reactions:fix_mixture_equivalents afterwards -- restoring the components is exactly what
# lets it compute the right equivalent for these reactions, and until then it reports them as
# needing no repair.
namespace :publications do
  desc 'Restore mixture components dropped from published copies (dry run unless [apply])'
  task :backfill_mixture_components, [:mode] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    reporter = PublishedMixtureComponents::Reporter.new(apply: apply)
    PublishedMixtureComponents::Runner.new(apply: apply, reporter: reporter).run
    reporter.summary
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module PublishedMixtureComponents
  # One published copy and the private sample its components come from, or the reason there is
  # no safe source for it.
  Pair = Struct.new(:copy, :original, :error)

  module_function

  # A completed publication is frozen and its DOI is registered; touching one is a deliberate act.
  # Resolved in a method rather than a constant: rake loads every .rake file before `:environment`
  # has booted Rails, so Publication does not exist yet at file-load time.
  def frozen_states
    [Publication::STATE_COMPLETED]
  end

  def publications
    scope = Publication.where(element_type: %w[Reaction Sample])
    if ENV['PUBLICATION_IDS'].present?
      scope = scope.where(id: ENV['PUBLICATION_IDS'].split(',').map { |id| id.strip.to_i })
    end
    scope = scope.where(published_by: ENV['USER_ID'].to_i) if ENV['USER_ID'].present?
    scope.order(:id)
  end

  def empty_mixture?(sample)
    sample.present? && sample.sample_type == Sample::SAMPLE_TYPE_MIXTURE && sample.components.empty?
  end

  def pairs_for(publication)
    case publication.element_type
    when 'Sample' then sample_pairs(publication)
    when 'Reaction' then reaction_pairs(publication)
    else []
    end
  end

  def sample_pairs(publication)
    copy = publication.element
    return [] unless empty_mixture?(copy)

    [pair_for(copy, publication.original_element)]
  end

  def reaction_pairs(publication)
    reaction = publication.element
    return [] if reaction.nil?

    reaction.reactions_samples.filter_map do |row|
      next unless empty_mixture?(row.sample)

      pair_for(row.sample, original_sample_for(publication.original_element, row))
    end
  end

  def original_sample_for(original_reaction, row)
    return nil if original_reaction.nil?

    matches = original_reaction.reactions_samples.select do |candidate|
      candidate.type == row.type && candidate.position == row.position
    end
    matches.size == 1 ? matches.first.sample : nil
  end

  def pair_for(copy, original)
    return Pair.new(copy, nil, 'no original sample to copy from') if original.nil?
    return Pair.new(copy, nil, 'original carries no components either') if original.components.empty?

    tagged = original.tag&.taggable_data&.dig('public_sample')
    return Pair.new(copy, nil, "original tag points at sample #{tagged.inspect}, not the copy") if tagged != copy.id

    Pair.new(copy, original, nil)
  end

  # Processes one publication at a time so a single bad record cannot abort the sweep.
  class Runner
    def initialize(apply:, reporter:)
      @apply = apply
      @reporter = reporter
      @include_completed = ENV['INCLUDE_COMPLETED'].to_s.casecmp('true').zero?
      @seen = Set.new
    end

    def run
      scope = PublishedMixtureComponents.publications
      @reporter.scanned(scope.count)

      scope.find_each do |publication|
        process(publication)
      rescue StandardError => e
        @reporter.failed(publication, e)
      end
    end

    private

    # A sample published inside a reaction can also carry a Publication of its own, so the same
    # copy is reachable twice. Restore it once.
    def process(publication)
      PublishedMixtureComponents.pairs_for(publication).each do |pair|
        next unless @seen.add?(pair.copy.id)

        next @reporter.skipped(publication, pair.copy, pair.error) if pair.error

        if PublishedMixtureComponents.frozen_states.include?(publication.state) && !@include_completed
          next @reporter.skipped(publication, pair.copy,
                                 "publication is #{publication.state} " \
                                 '- pass INCLUDE_COMPLETED=true to include it')
        end

        @reporter.restoring(publication, pair)
        next unless @apply

        Repo::SubmissionApis.duplicate_components(pair.copy, pair.original)
      end
    end
  end

  # Collects the plan and prints it. Kept separate so a dry run and a real run report identically.
  class Reporter
    def initialize(apply:)
      @apply = apply
      @restored = []
      @skips = []
      @failures = []
      puts(@apply ? '== APPLYING backfill ==' : '== DRY RUN (pass [apply] to write) ==')
    end

    def scanned(count)
      puts "Scanning #{count} publication(s) for published mixtures with no components."
      puts
    end

    def restoring(publication, pair)
      @restored << { publication_id: publication.id, sample_id: pair.copy.id,
                     components: pair.original.components.count, state: publication.state }
      puts format(
        '  pub %<pub>-7d %<state>-10s %<kind>-8s  sample %<copy>-7d <- %<orig>-7d  %<count>d component(s)',
        pub: publication.id, state: publication.state, kind: publication.element_type,
        copy: pair.copy.id, orig: pair.original.id, count: pair.original.components.count
      )
    end

    def skipped(publication, copy, reason)
      @skips << [publication.id, copy.id, reason]
    end

    def failed(publication, error)
      @failures << [publication.id, error.message]
      puts "  pub #{publication.id}  FAILED: #{error.message}"
    end

    def summary
      puts
      puts '-' * 78
      puts "restored: #{@restored.size} sample(s), #{@restored.sum { |r| r[:components] }} component(s)"
      @restored.group_by { |r| r[:state] }.each { |state, rows| puts "          #{rows.size}x #{state}" }
      puts "skipped : #{@skips.size}"
      @skips.group_by(&:last).each { |reason, rows| puts "          #{rows.size}x #{reason}" }
      puts "failed  : #{@failures.size}"
      puts '(dry run - nothing was written)' unless @apply
    end
  end
end
