# frozen_string_literal: true

# Rake interface for Repo::AnalysisPulprogAudit
#
# Compares the CHMO term of every NMR analysis in a collection against the pulse
# program the spectrometer recorded in the Bruker zip attached to it, and can
# correct the ones that disagree. Reads the zips out of the attachment store, so
# the folder the data was imported from does not have to be present.
#
# Usage:
#   rake 'analysis:pulprog_check[15895]'   # report only, writes nothing
#   rake 'analysis:pulprog_fix[15895]'     # apply the corrections

namespace :analysis do
  desc 'report analyses whose ontology disagrees with the Bruker PULPROG: [collection_id]'
  task :pulprog_check, %i[collection_id] => :environment do |_t, args|
    abort("Usage: rake 'analysis:pulprog_check[<collection_id>]'") if args[:collection_id].blank?

    Repo::AnalysisPulprogAudit.new(
      collection_id: Integer(args[:collection_id]),
      dry_run: true,
    ).run
  end

  desc 'correct analyses whose ontology disagrees with the Bruker PULPROG: [collection_id]'
  task :pulprog_fix, %i[collection_id] => :environment do |_t, args|
    abort("Usage: rake 'analysis:pulprog_fix[<collection_id>]'") if args[:collection_id].blank?

    audit = Repo::AnalysisPulprogAudit.new(
      collection_id: Integer(args[:collection_id]),
      dry_run: false,
    ).run
    puts "corrected #{audit.mismatches.size} analyses"
  end
end
