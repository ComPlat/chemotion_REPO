# frozen_string_literal: true

# == Schema Information
#
# Table name: ols_term_lookups
#
#  id         :bigint           not null, primary key
#  data       :jsonb            not null
#  ontology   :string           not null
#  term_id    :string           not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
# Indexes
#
#  index_ols_term_lookups_on_ontology_and_term_id  (ontology,term_id) UNIQUE
#

# The OLS answer for one ontology term, kept for good (see JsonLd::BaseJsonLdService#ols_load_term_info).
# Delete a row to have the term looked up again.
class OlsTermLookup < ApplicationRecord
  def self.data_for(ontology, term_id)
    find_by(ontology: ontology, term_id: term_id)&.data
  end

  # Only an answer that has the term is kept; a miss is asked again next time,
  # and so is a term that could not be written.
  def self.remember(ontology, term_id, data)
    return if terms(data).blank?

    now = Time.current
    row = { ontology: ontology, term_id: term_id, data: data, created_at: now, updated_at: now }
    upsert(row, unique_by: %i[ontology term_id]) # rubocop:disable Rails/SkipsModelValidations
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.error("OLS term #{term_id} not kept: #{e.message}")
    nil
  end

  # The terms of an OLS answer, or nil when it is not shaped like one.
  def self.terms(data)
    embedded = data['_embedded'] if data.is_a?(Hash)
    terms = embedded['terms'] if embedded.is_a?(Hash)
    terms if terms.is_a?(Array)
  end
end
