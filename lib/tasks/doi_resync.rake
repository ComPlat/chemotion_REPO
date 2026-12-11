# frozen_string_literal: true

# Rake interface for Repo::DoiResync
#
# Repairs publication trees whose DOI reservation was orphaned or left on a
# stale structure by the pre-fix Publishing#check_doi. Any publication id in the
# tree will do -- the whole tree is checked from its root.
#
# Usage:
#   rake doi:audit                  # list every publication with a broken DOI link
#   rake 'doi:resync_check[64471]'  # report only, writes nothing
#   rake 'doi:resync[64471]'        # apply
namespace :doi do
  desc 'list publications whose DOI is orphaned or belongs to another element'
  task audit: :environment do
    rows = Publication.joins(:doi)
                      .where('dois.minted IS NOT TRUE AND dois.minted_at IS NULL')
                      .where.not(state: Publication::STATE_COMPLETED)
                      .where('dois.doiable_id IS NULL OR dois.doiable_id <> publications.element_id ' \
                             'OR dois.doiable_type <> publications.element_type')
                      .order(:id)

    rows.each do |pub|
      puts format('publication %<id>-7s %<type>-10s element %<element>-9s state %<state>-10s doi %<doi>s',
                  id: pub.id, type: pub.element_type, element: pub.element_id,
                  state: pub.state, doi: pub.doi.full_doi)
    end
    puts "#{rows.size} publication(s) need a resync"
  end

  desc 'report what a DOI resync would change: [publication_id]'
  task :resync_check, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'doi:resync_check[<publication_id>]'") if args[:publication_id].blank?

    Repo::DoiResync.new(publication_id: Integer(args[:publication_id]), dry_run: true).run
  end

  desc 'reserve replacement DOIs and repoint the publications: [publication_id]'
  task :resync, %i[publication_id] => :environment do |_t, args|
    abort("Usage: rake 'doi:resync[<publication_id>]'") if args[:publication_id].blank?

    Repo::DoiResync.new(publication_id: Integer(args[:publication_id]), dry_run: false).run
  end
end
