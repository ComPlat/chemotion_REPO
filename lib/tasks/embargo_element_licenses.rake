# frozen_string_literal: true

# Rake interface for Repo::EmbargoElementLicensesBackfill
#
# Usage:
#   rake embargo:element_licenses_audit             # list the bundles to fill, writes nothing
#   rake 'embargo:element_licenses_backfill[1234]'  # apply to one bundle (publication id)
#   rake embargo:element_licenses_backfill_all      # apply to every bundle still missing it
namespace :embargo do
  desc 'list embargo bundles without element_licenses'
  task element_licenses_audit: :environment do
    Repo::EmbargoElementLicensesBackfill.new(dry_run: true).run
  end

  desc 'store element_licenses on one embargo bundle: [publication_id]'
  task :element_licenses_backfill, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'embargo:element_licenses_backfill[<publication_id>]'") if args[:publication_id].blank?

    Repo::EmbargoElementLicensesBackfill.new(publication_id: Integer(args[:publication_id]), dry_run: false).run
  end

  desc 'store element_licenses on every embargo bundle still missing it'
  task element_licenses_backfill_all: :environment do
    Repo::EmbargoElementLicensesBackfill.new(dry_run: false).run
  end
end
