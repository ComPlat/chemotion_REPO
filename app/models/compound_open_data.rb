# frozen_string_literal: true

# == Schema Information
#
# Table name: compound_open_data_caches
#
#  id               :bigint           not null, primary key
#  synced_at        :datetime         not null
#  x_cano_smiles    :string
#  x_created_at     :datetime
#  x_data           :jsonb
#  x_external_label :string
#  x_inchikey       :string
#  x_name           :string
#  x_short_label    :string
#  x_stereo         :jsonb
#  x_sum_formular   :string
#  x_updated_at     :datetime
#  x_id             :integer
#  x_sample_id      :integer
#
# Indexes
#
#  index_compound_open_data_caches_on_x_inchikey  (x_inchikey)
#  index_compound_open_data_caches_on_xid         (((x_data ->> 'xid'::text)))
#

# The Compound Platform's open data, read from the local copy that
# RefreshCompoundOpenDataJob syncs from the remote foreign table
# (`compound_open_data`). Requests never query the remote server.
class CompoundOpenData < ApplicationRecord
  self.table_name = 'compound_open_data_caches'
  default_scope { order(x_created_at: :desc) }

  # Compound data only decorates the response, so degrade to `fallback`
  # instead of failing the whole request if the copy cannot be read.
  #
  # The block MUST materialize (`to_a`, `pluck`, `first`, ...): a relation
  # returned from here would re-run the query later, outside this rescue.
  def self.safe_fetch(fallback = [])
    yield
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.warn("CompoundOpenData (#{table_name}) unavailable: #{e.message}")
    fallback
  end
end
