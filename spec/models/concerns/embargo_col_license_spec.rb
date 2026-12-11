# frozen_string_literal: true

require 'rails_helper'

describe EmbargoCol do
  describe '.most_restrictive_license' do
    it 'picks the most restrictive licence' do
      expect(Publication.most_restrictive_license(['CC0', 'CC BY-SA', 'CC BY'])).to eq('CC BY-SA')
      expect(Publication.most_restrictive_license(['CC0', 'No License'])).to eq('No License')
      expect(Publication.most_restrictive_license(%w[CC0 CC0])).to eq('CC0')
    end

    it 'reads a missing licence as the default CC BY-SA' do
      expect(Publication.most_restrictive_license(['CC BY', nil])).to eq('CC BY-SA')
    end

    it 'reads a licence that is not offered as No License' do
      expect(Publication.most_restrictive_license(%w[CC0 GPL])).to eq('No License')
    end

    it 'has none without submissions' do
      expect(Publication.most_restrictive_license([])).to be_nil
    end
  end

  describe '#refresh_embargo_metadata' do
    let(:user) { create(:person) }
    let(:collection) { create(:collection, label: 'AB_2026-10-23') }
    let(:state) { Publication::STATE_PENDING }
    let!(:col_pub) do
      create(:publication, element: collection, element_type: 'Collection', state: state,
                           published_by: user.id, taggable_data: { 'label' => collection.label, 'license' => 'CC0' })
    end

    before do
      allow(col_pub).to receive(:persit_datacite_metadata_xml!)
      { 'CC0' => create(:sample), 'CC BY-SA' => create(:sample) }.each do |license, sample|
        create(:publication, element: sample, state: Publication::STATE_REVIEWED, published_by: user.id,
                             taggable_data: { 'license' => license })
        CollectionsSample.create!(collection: collection, sample: sample)
      end
    end

    it 'gives the bundle the most restrictive licence of its submissions' do
      col_pub.refresh_embargo_metadata

      expect(col_pub.reload.taggable_data['license']).to eq('CC BY-SA')
    end

    it 'lists the licence of each submission' do
      col_pub.refresh_embargo_metadata

      licenses = col_pub.reload.taggable_data['element_licenses']
      expect(licenses.pluck('license')).to contain_exactly('CC0', 'CC BY-SA')
      expect(licenses.pluck('element_type')).to all(eq('Sample'))
    end

    it 'lists a scheme-only reaction with the other submissions' do
      reaction = create(:reaction)
      create(:publication, element: reaction, element_type: 'Reaction', state: Publication::STATE_REVIEWED,
                           published_by: user.id, taggable_data: { 'scheme_only' => true })
      CollectionsReaction.create!(collection: collection, reaction: reaction)

      col_pub.refresh_embargo_metadata

      entry = col_pub.reload.taggable_data['element_licenses'].find { |e| e['element_type'] == 'Reaction' }
      expect(entry).to include('element_id' => reaction.id, 'scheme_only' => true, 'doi' => nil,
                               'license' => 'CC BY-SA', 'state' => Publication::STATE_REVIEWED)
    end

    describe '#backfill_embargo_element_licenses!' do
      let(:state) { Publication::STATE_COMPLETED }

      it 'stores element_licenses and leaves the rest of the released bundle alone' do
        before = col_pub.reload.attributes.slice('metadata_xml', 'updated_at')

        col_pub.backfill_embargo_element_licenses!

        col_pub.reload
        expect(col_pub.taggable_data['element_licenses'].pluck('license')).to contain_exactly('CC0', 'CC BY-SA')
        expect(col_pub.taggable_data.except('element_licenses')).to eq('label' => collection.label, 'license' => 'CC0')
        expect(col_pub.attributes.slice('metadata_xml', 'updated_at')).to eq(before)
      end
    end

    context 'when the bundle has been released' do
      let(:state) { Publication::STATE_ACCEPTED }

      it 'keeps its licence' do
        col_pub.refresh_embargo_metadata

        expect(col_pub.reload.taggable_data['license']).to eq('CC0')
      end
    end
  end
end
