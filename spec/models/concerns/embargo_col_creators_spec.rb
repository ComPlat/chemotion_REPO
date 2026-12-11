# frozen_string_literal: true

require 'rails_helper'

describe EmbargoCol do
  describe '#refresh_embargo_metadata' do
    let(:user) { create(:person) }
    let(:author) { create(:person, first_name: 'Sylvia', last_name: 'Schroen') }
    let(:collection) { create(:collection, label: 'AB_2026-11-25') }
    let!(:col_pub) do
      create(:publication, element: collection, element_type: 'Collection', state: Publication::STATE_PENDING,
                           published_by: user.id, taggable_data: { 'label' => collection.label })
    end

    before { allow(col_pub).to receive(:persit_datacite_metadata_xml!) }

    def creator(affiliation_ids, extra = {})
      { 'id' => author.id, 'name' => author.name, 'affiliationIds' => affiliation_ids }.merge(extra)
    end

    def add_submission(creators)
      sample = create(:sample)
      create(:publication, element: sample, state: Publication::STATE_REVIEWED, published_by: user.id,
                           taggable_data: { 'creators' => creators })
      CollectionsSample.create!(collection: collection, sample: sample)
    end

    # The collection tag's copies come after every submission's, so they are always the later ones.
    def tag_creators(creators)
      tag = ElementTag.find_or_create_by(taggable_id: collection.id, taggable_type: 'Collection')
      tag.update!(taggable_data: { 'publication' => { 'creators' => creators } })
    end

    def bundle_creators
      col_pub.refresh_embargo_metadata
      col_pub.reload.taggable_data['creators']
    end

    # The review modal saves the bundle's authors to the collection tag with the `affiliations`
    # texts it renders added to each of them.
    it 'lists an author once when the collection tag holds a copy with other keys' do
      add_submission([creator([1])])
      tag_creators([creator([1], 'affiliations' => ['Old'])])

      expect(bundle_creators.pluck('id')).to eq([author.id])
    end

    # An author who linked an ORCID after an earlier submission.
    it 'keeps an ORCID that only a later copy of the author holds' do
      add_submission([creator([1])])
      tag_creators([creator([1], 'ORCID' => '0000-0002-1825-0097')])

      expect(bundle_creators.first['ORCID']).to eq('0000-0002-1825-0097')
    end

    it 'gives an author once every affiliation the submissions name' do
      add_submission([creator([1])])
      add_submission([creator([2, 1])])

      creators = bundle_creators
      expect(creators.pluck('id')).to eq([author.id])
      expect(creators.first['affiliationIds']).to contain_exactly(1, 2)
    end

    # A scheme-only reaction has no DOI of its own, so it stays out of the bundle's DOI list.
    it 'takes the authors and the contributor of a scheme-only reaction' do
      reaction = create(:reaction)
      create(:publication, element: reaction, element_type: 'Reaction', state: Publication::STATE_REVIEWED,
                           published_by: user.id,
                           taggable_data: { 'scheme_only' => true, 'creators' => [creator([1])],
                                            'author_ids' => [author.id], 'affiliation_ids' => [1],
                                            'contributors' => { 'id' => author.id, 'name' => author.name } })
      CollectionsReaction.create!(collection: collection, reaction: reaction)

      tag = col_pub.tap(&:refresh_embargo_metadata).reload.taggable_data
      expect(tag['creators'].pluck('id')).to eq([author.id])
      expect(tag).to include('author_ids' => [author.id], 'affiliation_ids' => [1],
                             'contributors' => { 'id' => author.id, 'name' => author.name },
                             'eids' => [], 'element_dois' => [])
    end
  end
end
