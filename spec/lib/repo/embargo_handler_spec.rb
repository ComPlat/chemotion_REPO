# frozen_string_literal: true

require 'rails_helper'

describe Repo::EmbargoHandler do
  # release_embargo marks the bundle released before it submits the entries one by one. When it
  # stops half-way, an administrator runs it again by hand, as before the nightly release.
  describe '.release_embargo' do
    let(:user) { create(:person) }
    let(:embargo_col) { create(:collection, user_id: user.id, label: 'AB_2026-11-26') }
    let!(:col_pub) do
      create(:publication, element: embargo_col, state: Publication::STATE_PENDING, published_by: user.id,
                           published_at: nil, taggable_data: { 'label' => embargo_col.label })
    end
    let(:sample) { create(:sample) }

    before do
      CollectionsSample.create!(sample: sample, collection: embargo_col)
      create(:publication, element: sample, state: Publication::STATE_ACCEPTED, published_by: user.id)
      review = instance_double(Repo::ReviewProcess, element_submit: nil)
      allow(Repo::ReviewProcess).to receive(:new).and_return(review)
      allow(described_class).to receive(:handle_embargo_collections)
      allow(ChemotionEmbargoPubchemJob).to receive(:perform_now)
      allow(ChemotionEmbargoPubchemJob).to receive(:set).and_return(ChemotionEmbargoPubchemJob)
      allow(ChemotionEmbargoPubchemJob).to receive(:perform_later)
    end

    it 'runs again on a bundle a stopped release left marked as released' do
      col_pub.update!(state: Publication::STATE_ACCEPTED)

      result = described_class.release_embargo(embargo_col.id, user.id)

      expect(result).to eq(message: "Embargo #{embargo_col.label} has been released")
      expect(Repo::ReviewProcess).to have_received(:new).once
    end

    it 'tells a stopped release from a refused one' do
      allow(Repo::ReviewProcess).to receive(:new).and_raise('DataCite is down')
      allow(Message).to receive(:create_msg_notification)

      result = described_class.release_embargo(embargo_col.id, user.id)

      expect(result).to include(error: 'DataCite is down', aborted: true)
    end

    # Nothing was marked yet, so the bundle can simply be requested again.
    it 'reports an error before the bundle was marked released as not aborted' do
      allow(Message).to receive(:create_msg_notification)

      result = described_class.release_embargo(embargo_col.id, 0)

      expect(result).to include(:error)
      expect(result).not_to have_key(:aborted)
      expect(col_pub.reload.state).to eq(Publication::STATE_PENDING)
    end
  end

  describe '.create_embargo_bundle' do
    let(:user) { create(:person) }

    # The bundle is shared from the system user.
    before { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }

    it 'creates the bundle without a licence; its submissions give it one' do
      bundle = described_class.create_embargo_bundle(user, 'AB_2026-10-16')

      expect(bundle.publication.taggable_data).not_to have_key('license')
    end
  end

  # Releasing a bundle moves it under the submitter's 'Published Elements'
  # collection. The move used to write a bare '<id>' into `ancestry` through
  # `update_columns`, which is the pre-4.x materialized_path shape and slips past
  # the format validation. Everything that resolves a bundle with
  # "ancestry LIKE '%/<id>/%'" -- the publication search EMBARGOES facet among
  # them -- then stops seeing it, while its publications stay listed.
  describe '.handle_embargo_collections' do
    # The system user must exist before the submitter: User's
    # create_chemotion_public_collection shares the publication collections *from*
    # it, and skips silently when it is missing.
    let!(:chemotion) { User.chemotion_user || create(:person, email: ENV.fetch('SYS_EMAIL', nil)) }
    let(:user) { create(:person) }
    let(:published_col) { user.published_collection }
    let(:embargo_col) { create(:collection, user_id: chemotion.id, label: 'ABC_2026-01-30') }

    # The sync row create_embargo_bundle leaves behind; the release re-points it.
    before do
      create(:sync_collections_user, user_id: user.id, shared_by_id: chemotion.id,
                                     collection_id: embargo_col.id, fake_ancestry: '0')
    end

    it 'stores the ancestry in materialized_path2 form, not as a bare id' do
      described_class.handle_embargo_collections(embargo_col, user)

      expect(embargo_col.reload.ancestry).to eq("#{published_col.ancestry}#{published_col.id}/")
      expect(embargo_col.ancestry).to match(%r{\A(/\d+)+/\z})
    end

    it 'leaves the bundle findable by the "/<id>/" match the search facet uses' do
      described_class.handle_embargo_collections(embargo_col, user)

      found = Collection.where(id: embargo_col.id).where('ancestry LIKE ?', "%/#{published_col.id}/%")
      expect(found).to exist
    end

    it 'makes the bundle a child of the published collection' do
      described_class.handle_embargo_collections(embargo_col, user)

      expect(published_col.children.reload).to include(embargo_col)
    end

    it 'raises instead of orphaning the bundle when there is no published collection' do
      allow(user).to receive(:published_collection).and_return(nil)

      expect { described_class.handle_embargo_collections(embargo_col, user) }
        .to raise_error(/no 'Published Elements' collection/)
      expect(embargo_col.reload.ancestry).to eq('/')
    end
  end
end
