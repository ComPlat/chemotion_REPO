# frozen_string_literal: true

require 'rails_helper'

# Scheme-only publications made before their DOIs were hidden still record the reserved DOI.
describe Repo::SchemeOnlyDoiCleanup do
  let(:sample) { create(:sample) }
  let!(:publication) do
    create(:publication, element: sample, metadata_xml: '<r/>', oai_metadata_xml: '<r/>',
                         taggable_data: { 'scheme_only' => true, 'doi' => '10.x/IK', 'author_ids' => [1] })
  end
  let!(:regular) do
    create(:publication, element_type: 'Sample', metadata_xml: '<r/>', taggable_data: { 'doi' => '10.x/REG' })
  end

  before do
    sample.tag.update!(taggable_data: sample.tag.taggable_data.merge('publication' => { 'doi' => '10.x/IK', 'x' => 1 }))
  end

  def run(dry_run:)
    described_class.new(dry_run: dry_run, out: StringIO.new).run
  end

  it 'only reports in a dry run' do
    expect(run(dry_run: true)).to eq(1)
    expect(publication.reload.taggable_data['doi']).to eq('10.x/IK')
  end

  describe 'a real run' do
    before { run(dry_run: false) }

    it 'removes the DOI from the publication and its stored DataCite record' do
      expect(publication.reload.taggable_data).to eq('scheme_only' => true, 'author_ids' => [1])
      expect(publication.metadata_xml).to be_nil
    end

    it 'removes the DOI from the element tag' do
      expect(sample.tag.reload.taggable_data['publication']).to eq('x' => 1)
    end

    it 'moves its unregistered DOI out of the numbering of registered ones' do
      expect(publication.doi.reload).to be_scheme_only
      expect(regular.doi.reload).not_to be_scheme_only
    end

    it 'leaves other publications alone, and has nothing left to do' do
      expect(regular.reload.taggable_data['doi']).to eq('10.x/REG')
      expect(run(dry_run: false)).to eq(0)
    end
  end
end
