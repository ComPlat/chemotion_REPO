# frozen_string_literal: true

require 'rails_helper'

# A scheme-only reaction publishes its scheme only, so its NMR data is not sent to nmrXiv.
RSpec.describe Publication do
  let(:reaction) { create(:reaction) }
  let(:publication) do
    create(:publication, element: reaction, element_type: 'Reaction', state: Publication::STATE_COMPLETED,
                         taggable_data: { 'scheme_only' => scheme_only })
  end

  before { allow(ExternalServicesConfig).to receive(:nmrxiv_enabled?).and_return(true) }

  describe '#trigger_nmrxiv_upload' do
    let(:queue) { double('delayed publication', call_nmrxiv_service: nil) } # rubocop:disable RSpec/VerifiedDoubles

    before do
      allow(publication).to receive(:delay).and_return(queue)
    end

    context 'when the reaction is scheme-only' do
      let(:scheme_only) { true }

      it 'queues no upload' do
        publication.send(:trigger_nmrxiv_upload)

        expect(publication).not_to have_received(:delay)
      end
    end

    context 'when the reaction is a full submission' do
      let(:scheme_only) { false }

      it 'queues the upload' do
        publication.send(:trigger_nmrxiv_upload)

        expect(queue).to have_received(:call_nmrxiv_service)
      end
    end
  end

  describe NmrxivAutoUploadService do
    let(:scheme_only) { true }

    before { allow(ExternalToken).to receive(:for_user) }

    # A job queued before the trigger checked scheme_only.
    it 'skips a scheme-only publication before looking for a token' do
      described_class.new(publication.id).call

      expect(ExternalToken).not_to have_received(:for_user)
    end
  end
end
