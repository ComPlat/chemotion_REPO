# frozen_string_literal: true

# Writes the JSON-LD file of published publications that have none (see JsonLdFile): those
# published before it was stored at publish time, or whose file is gone, e.g. on a host whose
# public/zip was not copied over. Building it looks terms up at OLS and citations at dx.doi.org,
# so a run takes a while; it can be stopped and re-run, and picks up where it left off.
#
# Usage:
#   bundle exec rake publications:store_json_ld
#   LIMIT=100 bundle exec rake publications:store_json_ld
#   ALL=true  bundle exec rake publications:store_json_ld   # rewrite every file too
#   ALL=true TYPES=Sample,Reaction bundle exec rake publications:store_json_ld   # only these
namespace :publications do
  desc 'Write the JSON-LD file of published publications that have none ' \
       '(ALL=true rewrites every one, TYPES=Sample,Reaction limits the element types)'
  task store_json_ld: :environment do
    all = ENV['ALL'] == 'true'
    limit = ENV['LIMIT'].to_i
    types = ENV['TYPES'].to_s.split(',').map(&:strip).reject(&:empty?)
    processed = stored = 0
    # Collections have no JSON-LD.
    scope = Publication.where(state: Publication::STATE_COMPLETED).where.not(element_type: 'Collection')
    scope = scope.where(element_type: types) if types.any?
    scope.find_each do |pub|
      break if limit.positive? && processed >= limit
      next if !all && pub.json_ld_file_path && File.exist?(pub.json_ld_file_path)

      # store_json_ld! logs a failure instead of raising; it says whether it wrote the file.
      processed += 1
      stored += 1 if pub.store_json_ld!
    end
    puts "stored #{stored} of #{processed}, #{processed - stored} failed (see log/publication.log)"
  end
end
