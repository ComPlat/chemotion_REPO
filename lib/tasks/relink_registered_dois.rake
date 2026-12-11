# frozen_string_literal: true

# Links registered DOIs back to the element they were published for.
#
# The pre-fix Publishing#check_doi released an element's DOI whenever its structure or analysis
# type was edited, even after publication. The DOI stayed registered at DataCite and the
# publication kept pointing at it, but `doiable` was cleared, so the element itself shows no DOI.
# A registered DOI must keep resolving, so it is linked back rather than replaced -- for an edited
# structure the page then shows the edited structure under the DOI it was published with.
#
# The DOI is also marked minted: doi_registered? reads that, and without it the next save of an
# edited element would release the DOI again.
#
# Usage:
#   bundle exec rake doi:relink_registered           # dry run, lists what it would relink
#   bundle exec rake 'doi:relink_registered[apply]'  # relink
#   IDS=4228,6363 bundle exec rake 'doi:relink_registered[apply]'   # publication ids
#
# Only completed publications are touched, and only when the DOI belongs to no element, no other
# live publication uses it, and the element has no DOI of its own. A scheme-only reaction is
# reported and skipped: its DOI was never sent to DataCite, so there is nothing registered to link
# back. Re-running finds nothing left.
namespace :doi do
  desc 'link registered DOIs of completed publications back to their elements (dry run unless [apply])'
  task :relink_registered, %i[mode] => :environment do |_task, args|
    apply = args[:mode].to_s.casecmp('apply').zero?
    puts "mode: #{apply ? 'APPLY' : 'DRY RUN'}"
    counts = Hash.new(0)
    RelinkRegisteredDois.candidates.each do |pub|
      outcome, detail = RelinkRegisteredDois.relink(pub, apply: apply)
      counts[outcome] += 1
      puts format('  publication %<id>-6s %<el>-18s doi %<doi>-6s %<suffix>s: %<outcome>s %<detail>s',
                  id: pub.id, el: "#{pub.element_type}:#{pub.element_id}", doi: pub.doi_id,
                  suffix: pub.doi.suffix, outcome: outcome, detail: detail)
    end
    puts "done: #{counts.map { |k, v| "#{k}=#{v}" }.join(' ')}"
  end
end

# Namespaced so the rake file does not leak helper methods into Object.
module RelinkRegisteredDois
  module_function

  def candidates
    scope = Publication.joins(:doi).includes(:doi)
                       .where(state: Publication::STATE_COMPLETED)
                       .where.not(element_type: 'Collection')
                       .where('dois.doiable_type IS NULL OR dois.doiable_id IS NULL')
                       .order(:id)
    ids = ENV['IDS'].to_s.split(',').map { |id| id.strip.to_i }.reject(&:zero?)
    ids.any? ? scope.where(id: ids) : scope
  end

  def relink(pub, apply:)
    problem = check(pub)
    return [:skipped, problem] if problem
    return [:would_relink, ''] unless apply

    # update_columns: Doi#align_suffix rebuilds the suffix on save, and a registered suffix must not move
    pub.doi.update_columns(doiable_type: pub.element_type, doiable_id: pub.element_id, # rubocop:disable Rails/SkipsModelValidations
                           minted: true, minted_at: pub.doi.minted_at || pub.published_at || pub.updated_at)
    [:relinked, '']
  end

  def check(pub)
    return 'scheme-only reaction: its DOI is not registered at DataCite' if pub.scheme_only

    element = pub.element_type.constantize.find_by(id: pub.element_id)
    return 'element is missing' if element.nil?
    # the old release cleared only the type and left the id; that id must be this element's
    return 'DOI was left pointing at another id' unless [nil, pub.element_id].include?(pub.doi.doiable_id)
    return 'element already has a DOI of its own' if Doi.exists?(doiable: element)

    'another live publication uses this DOI' if Publication.where(doi_id: pub.doi_id).where.not(id: pub.id)
                                                           .where.not(state: Publication::STATE_DECLINED).exists?
  end
end
