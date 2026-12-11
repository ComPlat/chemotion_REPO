# frozen_string_literal: true

# Rebuilds the publication search stack at v04 so the whole publication page,
# including the Molecule Archive data type, runs on this one view (see
# db/views/mv_publication_search_snapshot_v04.sql for the new columns), and
# narrows the delta window from 12 to 6 hours. The MV refresh interval must not
# exceed the window, hence the 00/06/12/18 default for CRON_CONFIG_REPO_SEARCH_MV.
#
# The separate molecule archive stack (mv_molecule_archive_snapshot,
# v_molecule_archive_delta, v_molecule_archive) goes, and with it
# compound_open_data_locals, the always-empty stub view only that stack still
# joined.
#
# As in 20260727120000, the MV cannot be altered in place and v_publication_search
# depends on it and on the delta view, so the stack is dropped and rebuilt WITH
# DATA in dependency order, the union view included: it carries the window too.
class UpdatePublicationSearchToV04 < ActiveRecord::Migration[6.1]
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
  USER_LABEL_INDEX = [:user_label_ids, { using: :gin, name: 'idx_mv_pub_search_snapshot_user_label_ids' }].freeze

  # Only for `down`, which rebuilds the dropped archive stack as 20260508094003 made it.
  MOLECULE_ARCHIVE_INDEXES = [
    [:molecule_id,      { unique: true, name: 'idx_mv_mol_archive_snapshot_molecule_id' }],
    [:year_published,   { name: 'idx_mv_mol_archive_snapshot_year' }],
    [:max_published_at, { name: 'idx_mv_mol_archive_snapshot_max_published_at' }],
    [:provider,         { name: 'idx_mv_mol_archive_snapshot_provider' }],
    [:group_label,      { name: 'idx_mv_mol_archive_snapshot_group' }],
    [:embargo_label,    { name: 'idx_mv_mol_archive_snapshot_embargo' }],
    [:has_analyses,     { name: 'idx_mv_mol_archive_snapshot_has_analyses' }],
  ].freeze

  def up
    drop_view :v_molecule_archive
    drop_view :v_molecule_archive_delta
    drop_view :mv_molecule_archive_snapshot, materialized: true
    drop_view :compound_open_data_locals
    rebuild_publication_search(version: 4, indexes: INDEXES + [USER_LABEL_INDEX])
  end

  def down
    rebuild_publication_search(version: 3, indexes: INDEXES)
    create_view :compound_open_data_locals, version: 1
    create_view :mv_molecule_archive_snapshot, version: 2, materialized: true
    MOLECULE_ARCHIVE_INDEXES.each { |columns, options| add_index :mv_molecule_archive_snapshot, columns, **options }
    create_view :v_molecule_archive_delta, version: 3
    create_view :v_molecule_archive, version: 2
  end

  private

  def rebuild_publication_search(version:, indexes:)
    drop_view :v_publication_search
    drop_view :v_publication_search_delta
    drop_view :mv_publication_search_snapshot, materialized: true

    # WITH DATA: an unpopulated MV would make v_publication_search return only
    # the delta window of publications until the next refresh job runs.
    create_view :mv_publication_search_snapshot, version: version, materialized: true
    indexes.each { |columns, options| add_index :mv_publication_search_snapshot, columns, **options }

    create_view :v_publication_search_delta, version: version
    create_view :v_publication_search, version: version
  end
end
