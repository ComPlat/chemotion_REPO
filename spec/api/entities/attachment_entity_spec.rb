# frozen_string_literal: true

require 'rails_helper'

describe Entities::AttachmentEntity do
  describe '.represent' do
    subject(:entity) { described_class.represent(attachment) }

    let(:attachment) { create(:attachment) }

    context 'with sub-second precision in updated_at' do
      # Two images of one analysis are routinely written by a single save, a few
      # milliseconds apart. The formatted timestamp cannot tell them apart, so
      # the client orders by updated_at_micros instead.
      let(:earlier) { Time.zone.parse('2026-08-12 13:51:16.738642') }
      let(:later) { Time.zone.parse('2026-08-12 13:51:16.808664') }

      before { attachment.update_columns(updated_at: earlier) } # rubocop:disable Rails/SkipsModelValidations

      it 'formats updated_at to whole seconds, as before' do
        expect(grape_entity_as_hash[:updated_at]).to eq('12.08.2026, 13:51:16 +0000')
      end

      it 'exposes the full stored precision as microseconds' do
        expect(grape_entity_as_hash[:updated_at_micros]).to eq(1_786_542_676_738_642)
      end

      it 'separates two images that format to the same second' do
        newer = create(:attachment)
        newer.update_columns(updated_at: later) # rubocop:disable Rails/SkipsModelValidations

        first = described_class.represent(attachment).serializable_hash.to_h
        second = described_class.represent(newer).serializable_hash.to_h

        # Spelled out rather than compared to each other, so two nils cannot
        # make this pass.
        expect(first[:updated_at]).to eq('12.08.2026, 13:51:16 +0000')
        expect(second[:updated_at]).to eq('12.08.2026, 13:51:16 +0000')
        expect(second[:updated_at_micros] - first[:updated_at_micros]).to eq(70_022)
      end
    end
  end
end
