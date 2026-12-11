# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Reporter::Docx::Detail do
  subject(:detail) { described_class.new({}) }

  describe '#merge_items_symbols' do
    def analysis(text)
      { extended_metadata: { content: { 'ops' => [{ 'insert' => text }] } } }
    end

    def text_of(delta)
      delta.map { |op| op['insert'].is_a?(String) ? op['insert'] : '' }.join
    end

    let(:merged) { text_of(detail.send(:merge_items_symbols, [], items, '; ')) }

    context 'when every item has content' do
      let(:items) { [analysis('1H NMR'), analysis('MS'), analysis('IR')] }

      it 'joins them with the symbol' do
        expect(merged).to eq('1H NMR; MS; IR; ')
      end
    end

    # Regression: a `return` inside the reduce block used to exit the whole
    # method, so an analysis with empty content truncated the report and every
    # analysis after it (Mass, IR, UV-VIS, ...) was silently dropped.
    context 'when an item in the middle is blank' do
      let(:items) do
        [analysis('1H NMR'), analysis("\n"), analysis('MS'), analysis('IR')]
      end

      it 'skips the blank item and keeps the ones after it' do
        expect(merged).to eq('1H NMR; MS; IR; ')
      end
    end

    context 'when the first item is blank' do
      let(:items) { [analysis('  '), analysis('MS')] }

      it 'still returns the remaining items' do
        expect(merged).to eq('MS; ')
      end
    end

    context 'when every item is blank' do
      let(:items) { [analysis("\n"), analysis('  ')] }

      it 'returns the initial value' do
        expect(merged).to eq('')
      end
    end
  end
end
