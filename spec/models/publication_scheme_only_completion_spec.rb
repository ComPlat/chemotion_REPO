# frozen_string_literal: true

require 'rails_helper'

# A scheme-only reaction can be submitted with analyses, which gives its products
# publications of their own. On completion those products must land beside the
# reaction in the scheme-only collection, not in the public one, where they would
# show up as published samples with a DOI that is never registered.
RSpec.describe Publication do
  describe '#transition_from_completing_to_completed!' do
    let(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', 'chemotion@example.org')) }
    let!(:public_collection) do
      Collection.public_collection ||
        create(:collection, user_id: chemotion.id, label: ENV.fetch('PUBLIC_COLL', 'Public'))
    end
    let(:scheme_only_collection) { create(:collection, user_id: chemotion.id, label: 'Scheme-only reactions') }
    let(:submitter) { create(:person) }
    let(:sample) { create(:sample) }
    let(:publication) do
      create(:publication, element: sample, element_type: 'Sample', state: Publication::STATE_COMPLETING,
                           published_by: submitter.id,
                           taggable_data: { 'author_ids' => [submitter.id], 'scheme_only' => scheme_only })
    end

    before do
      allow(Collection).to receive_messages(scheme_only_reactions_collection: scheme_only_collection,
                                            public_collection_id: public_collection.id,
                                            element_to_review_collection: Collection.none,
                                            embargo_accepted_collection: nil)
      allow(publication).to receive_messages(generate_publication_zip!: nil, generate_chemotion_zip: nil,
                                             trigger_nmrxiv_upload: nil, element: sample)
      allow(sample).to receive(:update_publication_tag)
    end

    context 'when the sample is a product of a scheme-only reaction' do
      let(:scheme_only) { true }

      it 'puts it in the scheme-only collection only' do
        publication.transition_from_completing_to_completed!

        expect(sample.reload.collection_ids).to include(scheme_only_collection.id)
        expect(sample.collection_ids).not_to include(public_collection.id)
      end
    end

    context 'when the sample is a regular submission' do
      let(:scheme_only) { false }

      it 'puts it in the public collection' do
        publication.transition_from_completing_to_completed!

        expect(sample.reload.collection_ids).to include(public_collection.id)
        expect(sample.collection_ids).not_to include(scheme_only_collection.id)
      end
    end
  end
end
