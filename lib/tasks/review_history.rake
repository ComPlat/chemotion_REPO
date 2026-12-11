# frozen_string_literal: true

# Rake interface for Repo::ReviewHistoryRepair
#
# Repairs root publications whose review history is one step ahead of
# publications.state -- the partial write left by the pre-fix
# Repo::ReviewProcess#process, which committed save_comments before running the
# state transition. Such an element is stuck: the reviewer's button is disabled
# and the submitter is refused with a 401. Accepted publications whose history
# ends in a stray placeholder right after the accepted node get it dropped,
# which re-enables Revert.
#
# Usage:
#   rake review:audit                     # list every mismatch, writes nothing
#   rake 'review:repair_check[66809]'     # report one publication, writes nothing
#   rake 'review:repair[66809]'           # apply to one publication (any id in its tree)
#   rake review:repair_all                # apply to every repairable mismatch
namespace :review do
  desc 'list publications whose review history disagrees with the publication state'
  task audit: :environment do
    Repo::ReviewHistoryRepair.new(dry_run: true).run
  end

  desc 'report what a review history repair would change: [publication_id]'
  task :repair_check, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'review:repair_check[<publication_id>]'") if args[:publication_id].blank?

    Repo::ReviewHistoryRepair.new(publication_id: Integer(args[:publication_id]), dry_run: true).run
  end

  desc 'rewind (or, when accepted, drop) the trailing history node to match the state: [publication_id]'
  task :repair, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'review:repair[<publication_id>]'") if args[:publication_id].blank?

    Repo::ReviewHistoryRepair.new(publication_id: Integer(args[:publication_id]), dry_run: false).run
  end

  desc 'rewind (or, when accepted, drop) every repairable trailing history node'
  task repair_all: :environment do
    Repo::ReviewHistoryRepair.new(dry_run: false).run
  end
end
