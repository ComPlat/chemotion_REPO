# frozen_string_literal: true

require 'rails_helper'

# Releasing slows the publication pages down for hours, so the Release button only asks for it;
# EmbargoReleaseJob runs it at night.
describe Repo::EmbargoReleaseRequest do
  describe '.request' do
    let(:user) { create(:person) }
    let(:embargo_col) { create(:collection, user_id: user.id, label: 'AB_2026-11-26') }
    let!(:col_pub) do
      create(:publication, element: embargo_col, state: Publication::STATE_PENDING, published_by: user.id,
                           published_at: nil, taggable_data: { 'label' => embargo_col.label })
    end
    let(:sample) { create(:sample) }
    let!(:sample_pub) do
      CollectionsSample.create!(sample: sample, collection: embargo_col)
      create(:publication, element: sample, state: Publication::STATE_ACCEPTED, published_by: user.id)
    end
    let(:next_run) { Time.utc(2026, 11, 26, 22, 0) }

    before { allow(EmbargoReleaseJob).to receive(:next_run_at).and_return(next_run) }

    def request_of(pub)
      pub.reload.taggable_data[described_class::KEY]
    end

    it 'records who asked and when it runs' do
      result = described_class.request(embargo_col.id, user.id)

      expect(result[:message]).to include('2026-11-26 23:00 CET')
      expect(request_of(col_pub)).to include('requested_by' => user.id, 'scheduled_for' => next_run.iso8601)
    end

    it 'releases nothing yet' do
      allow(Repo::EmbargoHandler).to receive(:release_embargo)

      described_class.request(embargo_col.id, user.id)

      expect(Repo::EmbargoHandler).not_to have_received(:release_embargo)
      expect(col_pub.reload.state).to eq(Publication::STATE_PENDING)
    end

    it 'keeps the first request when asked again' do
      described_class.request(embargo_col.id, user.id)
      first = request_of(col_pub)

      result = described_class.request(embargo_col.id, user.id)

      expect(result[:message]).to include('already scheduled')
      expect(request_of(col_pub)).to eq(first)
    end

    it 'refuses while a submission is not accepted' do
      sample_pub.update!(state: Publication::STATE_REVIEWED)

      expect(described_class.request(embargo_col.id, user.id)[:error]).to match(/not all elements/)
      expect(request_of(col_pub)).to be_nil
    end

    it 'refuses an empty bundle' do
      CollectionsSample.where(collection: embargo_col).delete_all

      expect(described_class.request(embargo_col.id, user.id)[:error]).to match(/no elements/)
    end

    it 'refuses anyone who did not submit the bundle' do
      other = create(:person)

      expect(described_class.request(embargo_col.id, other.id)[:error]).to match(/only the owner/)
      expect(request_of(col_pub)).to be_nil
    end

    it 'refuses a bundle that has been released' do
      col_pub.update!(state: Publication::STATE_ACCEPTED)

      expect(described_class.request(embargo_col.id, user.id)[:error]).to match(/already been released/)
    end

    it 'gives no time when the nightly release is switched off' do
      allow(EmbargoReleaseJob).to receive(:next_run_at).and_return(nil)

      expect(described_class.request(embargo_col.id, user.id)[:message]).to include('next nightly release')
    end

    describe '.cancel' do
      it 'takes the request back and leaves the bundle pending' do
        described_class.request(embargo_col.id, user.id)

        result = described_class.cancel(embargo_col.id, user.id)

        expect(result[:message]).to include('cancelled')
        expect(request_of(col_pub)).to be_nil
        expect(col_pub.state).to eq(Publication::STATE_PENDING)
      end

      it 'keeps the rest of the bundle metadata' do
        described_class.request(embargo_col.id, user.id)

        described_class.cancel(embargo_col.id, user.id)

        expect(col_pub.reload.taggable_data).to eq('label' => embargo_col.label)
      end

      it 'says so when nothing is scheduled' do
        expect(described_class.cancel(embargo_col.id, user.id)[:error]).to match(/no scheduled release/)
      end

      it 'refuses once the bundle has been released' do
        col_pub.update!(state: Publication::STATE_ACCEPTED)

        expect(described_class.cancel(embargo_col.id, user.id)[:error]).to match(/already been released/)
      end
    end
  end
end
