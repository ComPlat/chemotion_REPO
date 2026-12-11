# frozen_string_literal: true

# Answers of the OLS (TIB terminology service) for the ontology terms in the
# JSON-LD of publications. A CHMO term does not change, so it is looked up once
# and read from here afterwards; publishing no longer waits on the remote
# service. Separate from ols_terms, which is the imported tree behind the
# analysis-type selector.
class CreateOlsTermLookups < ActiveRecord::Migration[6.1]
  def change
    create_table :ols_term_lookups do |t|
      t.string :ontology, null: false
      t.string :term_id, null: false
      t.jsonb :data, null: false
      t.timestamps
    end
    add_index :ols_term_lookups, %i[ontology term_id], unique: true
  end
end
