# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Concept do
  let(:inchikey) { 'CONCEPTSPECINCHIKEY' }
  let(:concept) { described_class.create!(doi: create(:doi, inchikey: inchikey, version_count: nil)) }

  def version(count)
    create(:publication, element_type: 'Sample', concept_id: concept.id,
                         doi: create(:doi, inchikey: inchikey, version_count: count))
  end

  describe '#latest_publication' do
    # the suffix sorts as text, where '/V9' comes after '/V10'
    it 'is the highest version, past nine' do
      v9 = version(9)
      v10 = version(10)

      expect(concept.latest_publication).to eq(v10)
      expect(concept.publications_newest_first).to eq([v10, v9])
    end
  end
end
