# frozen_string_literal: true

require 'rails_helper'

describe RepoSearchHelpers do
  let(:helper) do
    Class.new do
      include RepoSearchHelpers
    end.new
  end
  let(:user) { create(:person) }

  describe '#suggest_embargo' do
    let(:published_elements) do
      create(:collection, user_id: user.id, label: 'Published Elements')
    end

    before do
      %w[ABC_2024-01-01 O'Brien_2024-01-01].each do |label|
        create(:collection, user_id: user.id, label: label, parent: published_elements)
      end
    end

    def suggested(query)
      helper.suggest_embargo(user, query)[:suggestions].pluck(:name)
    end

    it 'suggests the embargo bundles whose label starts with the query' do
      expect(suggested('ABC')).to eq(['ABC_2024-01-01'])
    end

    # Regression: the query was interpolated into the SQL, so a quote broke the statement (and
    # could carry SQL of its own); the error was rescued into an empty list.
    it 'matches a query with a quote literally' do
      expect(suggested("O'B")).to eq(["O'Brien_2024-01-01"])
    end

    it 'matches LIKE wildcards in the query literally' do
      expect(suggested('%')).to be_empty
    end
  end
end
