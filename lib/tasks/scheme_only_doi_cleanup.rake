# frozen_string_literal: true

# Rake interface for Repo::SchemeOnlyDoiCleanup
#
# Removes the reserved DOI scheme-only publications recorded, and moves their unregistered DOIs
# out of the numbering of the registered ones.
#
# Usage:
#   rake publications:scheme_only_doi_audit              # list what would be removed, writes nothing
#   rake 'publications:scheme_only_doi_cleanup[1234]'    # apply to one publication
#   rake publications:scheme_only_doi_cleanup_all        # apply to every scheme-only publication
namespace :publications do
  desc 'list scheme-only publications that still record their reserved DOI'
  task scheme_only_doi_audit: :environment do
    Repo::SchemeOnlyDoiCleanup.new(dry_run: true).run
  end

  desc 'remove the reserved DOI a scheme-only publication records: [publication_id]'
  task :scheme_only_doi_cleanup, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'publications:scheme_only_doi_cleanup[<publication_id>]'") if args[:publication_id].blank?

    Repo::SchemeOnlyDoiCleanup.new(publication_id: Integer(args[:publication_id]), dry_run: false).run
  end

  desc 'remove the reserved DOI every scheme-only publication records'
  task scheme_only_doi_cleanup_all: :environment do
    Repo::SchemeOnlyDoiCleanup.new(dry_run: false).run
  end
end
