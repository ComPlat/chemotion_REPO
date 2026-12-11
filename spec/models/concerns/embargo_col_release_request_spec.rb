# frozen_string_literal: true

require 'rails_helper'

# A release request lives in the bundle publication's taggable_data, which the refresh rebuilds.
# The request is written and cleared by single UPDATEs (Repo::EmbargoReleaseRequest); a refresh that
# loaded the publication before must not write its old copy back over them.
describe EmbargoCol do
  describe '#refresh_embargo_metadata and a release request' do
    let(:key) { Repo::EmbargoReleaseRequest::KEY }
    let(:user) { create(:person) }
    let(:collection) { create(:collection, label: 'AB_2026-11-27') }
    let!(:col_pub) do
      create(:publication, element: collection, element_type: 'Collection', state: Publication::STATE_PENDING,
                           published_by: user.id, published_at: nil, taggable_data: { 'label' => collection.label })
    end

    # Loaded before the request changes, as a refresh running alongside would have it.
    let(:loaded) { Publication.find(col_pub.id).tap { |pub| allow(pub).to receive(:persit_datacite_metadata_xml!) } }

    def stored
      Publication.where(id: col_pub.id).pick(:taggable_data)
    end

    it 'does not bring back a request cleared after it was loaded' do
      Repo::EmbargoReleaseRequest.record(col_pub, user)
      loaded
      Repo::EmbargoReleaseRequest.clear(col_pub)

      loaded.refresh_embargo_metadata

      expect(stored).not_to have_key(key)
    end

    it 'keeps a request recorded after it was loaded' do
      loaded
      Repo::EmbargoReleaseRequest.record(col_pub, user)

      loaded.refresh_embargo_metadata

      expect(stored[key]).to include('requested_by' => user.id)
    end

    it 'leaves metadata written after the request was loaded in place' do
      loaded
      Publication.where(id: col_pub.id).update_all(taggable_data: { 'label' => collection.label, 'eids' => [42] }) # rubocop:disable Rails/SkipsModelValidations

      Repo::EmbargoReleaseRequest.record(loaded, user)

      expect(stored).to include('eids' => [42], key => a_hash_including('requested_by' => user.id))
    end
  end
end
