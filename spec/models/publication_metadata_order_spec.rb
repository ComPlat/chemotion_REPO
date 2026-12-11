# frozen_string_literal: true

require 'rails_helper'

# A stored record is compared with a regenerated one to decide whether DataCite needs an update
# (Publication#refresh_registered_metadata!, publications:refresh_version_metadata), so the record
# must come out the same whatever order the database happens to return rows in.
RSpec.describe Publication do
  let(:sample) { create(:sample) }
  let(:publication) do
    create(:publication, element: sample, taggable_data: { 'creators' => [], 'affiliations' => {} })
  end
  let(:analyses) { Container.analyses_container(sample.container.id).first }

  def add_analysis(id, kind)
    create(:analysis_container, id: id, parent: analyses).tap do |analysis|
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('kind' => kind))
    end
  end

  it 'lists the assays by id, whatever order the database returns them in' do
    # created in reverse id order, so a scan in storage order lists them backwards
    add_analysis(900_000_002, 'ASSAY_B')
    add_analysis(900_000_001, 'ASSAY_A')

    xml = publication.datacite_metadata_xml

    expect(xml.index('ASSAY_A')).to be < xml.index('ASSAY_B')
  end
end
