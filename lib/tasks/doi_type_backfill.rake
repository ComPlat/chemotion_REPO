# frozen_string_literal: true

# Rake interface for Repo::DoiTypeBackfill
#
# Recovers `dois.doiable_type` on rows that have a `doiable_id` but no type, so
# that `element.doi` (has_one :doi, as: :doiable) resolves again. Rows with no
# `doiable_id` at all are out of scope -- there is nothing to infer a type from.
#
# Usage:
#   rake doi:type_audit             # list what would be filled in, writes nothing
#   rake 'doi:type_check[6402]'     # report one DOI, writes nothing
#   rake 'doi:type_backfill[6402]'  # apply to one DOI
#   rake doi:type_backfill_all      # apply to every recoverable row
namespace :doi do
  desc 'list DOIs whose doiable_type is missing but recoverable'
  task type_audit: :environment do
    Repo::DoiTypeBackfill.new(dry_run: true).run
  end

  desc 'report what a doiable_type backfill would change: [doi_id]'
  task :type_check, %i[doi_id] => :environment do |_t, args|
    abort("Usage: rake 'doi:type_check[<doi_id>]'") if args[:doi_id].blank?

    Repo::DoiTypeBackfill.new(doi_id: Integer(args[:doi_id]), dry_run: true).run
  end

  desc 'set doiable_type from the publication that points at the DOI: [doi_id]'
  task :type_backfill, %i[doi_id] => :environment do |_t, args|
    abort("Usage: rake 'doi:type_backfill[<doi_id>]'") if args[:doi_id].blank?

    Repo::DoiTypeBackfill.new(doi_id: Integer(args[:doi_id]), dry_run: false).run
  end

  desc 'set doiable_type on every recoverable DOI row'
  task type_backfill_all: :environment do
    Repo::DoiTypeBackfill.new(dry_run: false).run
  end
end
