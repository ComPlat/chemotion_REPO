# frozen_string_literal: true

# Rake interface for Repo::SchemeOnlyAnalysesBackfill
#
# Copies the analyses of the original reactions onto scheme-only submissions that
# are still in review and were submitted without any. Pass a submitter's user id,
# or 'all'; optional publication ids narrow it further.
#
# Usage:
#   rake 'scheme_only:analyses_check[1746]'          # report only, writes nothing
#   rake 'scheme_only:analyses[1746]'                # apply
#   rake 'scheme_only:analyses[all,64205 64206]'     # apply to these publications only
namespace :scheme_only do
  run = lambda do |args, dry_run|
    who = args[:published_by]
    abort("Usage: rake 'scheme_only:analyses[<user_id>|all(,<publication ids>)]'") if who.blank?

    Repo::SchemeOnlyAnalysesBackfill.new(
      published_by: who == 'all' ? nil : Integer(who),
      publication_ids: args[:publication_ids].presence&.split&.map { |id| Integer(id) },
      dry_run: dry_run,
    ).run
  end

  desc 'report the analyses a scheme-only backfill would add: [user_id|all, publication ids]'
  task :analyses_check, %i[published_by publication_ids] => :environment do |_t, args|
    run.call(args, true)
  end

  desc 'add the original analyses to scheme-only submissions in review: [user_id|all, publication ids]'
  task :analyses, %i[published_by publication_ids] => :environment do |_t, args|
    run.call(args, false)
  end
end
