# frozen_string_literal: true

# Keeps a local copy of the Compound Platform's open data.
#
# `compound_open_data` is a postgres_fdw foreign table. Until now every x-vial
# lookup (com_xvial(true), the CompoundOpenData model) read it live, so each
# publication search paid a round trip to the remote server, or failed along
# with it. RefreshCompoundOpenDataJob now copies the remote rows into
# compound_open_data_caches on a schedule, and requests only read that copy.
class CacheCompoundOpenDataLocally < ActiveRecord::Migration[6.1]
  def up
    # No created_at/updated_at: rows are replaced wholesale on every sync, so
    # synced_at says it all; x_created_at/x_updated_at are the remote's own.
    create_table :compound_open_data_caches do |t| # rubocop:disable Rails/CreateTableWithTimestamps
      t.integer :x_id
      t.integer :x_sample_id
      t.jsonb :x_data
      t.datetime :x_created_at
      t.datetime :x_updated_at
      t.string :x_inchikey
      t.string :x_sum_formular
      t.string :x_cano_smiles
      t.string :x_external_label
      t.string :x_short_label
      t.string :x_name
      t.jsonb :x_stereo
      t.datetime :synced_at, null: false
    end
    # Samples reach their compound through the x-vial number
    # (element_tags.taggable_data->'xvial'->>'num' = x_data->>'xid'); the
    # Compound Platform badge matches on the InChIKey.
    add_index :compound_open_data_caches, "(x_data ->> 'xid')", name: 'index_compound_open_data_caches_on_xid'
    add_index :compound_open_data_caches, :x_inchikey

    update_function :com_xvial, version: 3, revert_to_version: 2
  end

  # Not a `change`: Rails 6.1 cannot look an expression index back up to remove
  # it. Dropping the table takes both indexes with it.
  def down
    update_function :com_xvial, version: 2, revert_to_version: 3
    drop_table :compound_open_data_caches
  end
end
