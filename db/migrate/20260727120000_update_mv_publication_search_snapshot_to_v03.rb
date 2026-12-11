# frozen_string_literal: true

# Rewrites mv_publication_search_snapshot and v_publication_search_delta from
# v02 to v03. Same result set, same columns; the query body no longer runs its
# aggregates once per row. See db/views/mv_publication_search_snapshot_v03.sql
# for the analysis.
#
# Production baseline (2026-07-27): the v02 CONCURRENTLY refresh took
# 2,663,807 ms (44m24s) for 9,273 rows — 287 ms/row.
#
# The MV cannot be replaced in place and v_publication_search depends on both
# it and the delta view, so the whole three-object stack is dropped and rebuilt
# in dependency order.
#
# v03 also carries the 12h delta window (v02 used 36h). The union view has to be
# recreated here anyway, so it goes to v03 in the same step rather than being
# left at v02's 36h cutoff: v_publication_search takes snapshot rows *older* than
# its literal while the delta takes publications *newer* than its own, so a stack
# rebuilt with the two disagreeing would drop every row aged between them.
class UpdateMvPublicationSearchSnapshotToV03 < ActiveRecord::Migration[6.1]
  INDEXES = [
    [:publication_id,             { unique: true, name: 'idx_mv_pub_search_snapshot_pub_id' }],
    [:year_published,             { name: 'idx_mv_pub_search_snapshot_year' }],
    [%i[element_type element_id], { name: 'idx_mv_pub_search_snapshot_element' }],
    [:published_by,               { name: 'idx_mv_pub_search_snapshot_published_by' }],
    [:published_at,               { name: 'idx_mv_pub_search_snapshot_published_at' }],
    [:reaction_rxno,              { name: 'idx_mv_pub_search_snapshot_rxno' }],
    [:molecule_id,                { name: 'idx_mv_pub_search_snapshot_molecule_id' }],
    [:author_ids,                 { using: :gin, name: 'idx_mv_pub_search_snapshot_author_ids' }],
    [:ontology_term_ids,          { using: :gin, name: 'idx_mv_pub_search_snapshot_ontology_term_ids' }],
    [:institution_names,          { using: :gin, name: 'idx_mv_pub_search_snapshot_institution_names' }],
    [:embargo_label,              { name: 'idx_mv_pub_search_snapshot_embargo_label' }],
  ].freeze

  def up
    rebuild(mv_version: 3, delta_version: 3, union_version: 3)
  end

  # Rolling back repopulates the MV with the v02 body, which is the 44-minute
  # query. Expect the rollback to take that long.
  def down
    rebuild(mv_version: 2, delta_version: 2, union_version: 2)
  end

  private

  def rebuild(mv_version:, delta_version:, union_version:)
    drop_view :v_publication_search
    drop_view :v_publication_search_delta
    drop_view :mv_publication_search_snapshot, materialized: true

    # WITH DATA: an unpopulated MV would make v_publication_search return only
    # the last 12h of publications until the next refresh job runs.
    create_view :mv_publication_search_snapshot, version: mv_version, materialized: true
    INDEXES.each { |columns, options| add_index :mv_publication_search_snapshot, columns, **options }

    create_view :v_publication_search_delta, version: delta_version
    create_view :v_publication_search, version: union_version
  end
end
