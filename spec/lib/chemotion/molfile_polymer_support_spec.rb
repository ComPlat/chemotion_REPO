# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Chemotion::MolfilePolymerSupport do
  # A titled molfile, as Ketcher writes it. The title matters: the regression below only shows up
  # when the molfile does not already start with a newline.
  let(:ctab) do
    Chemotion::OpenBabelService.smiles_to_molfile('CCO').sub(/\A\n/, "null\n")
  end
  let(:empty_tag_molfile) { "#{ctab}\n> <PolymersList>\n\n$$$$" }
  let(:polymer_molfile) { "#{ctab}\n> <PolymersList>\n17s/120.00-120.00 19/2/60.00-60.00\n\n$$$$" }

  describe '.has_polymer_content?' do
    it 'is false for a molfile with no PolymersList tag' do
      expect(described_class.has_polymer_content?(ctab)).to be false
    end

    # Between #2655 and #3004 the Ketcher save path appended the tag unconditionally, so ordinary
    # structures carry an empty one. Treating those as polymers is what produced the synthetic
    # POLYMER_* molecules with no formula, weight or smiles.
    it 'is false for a PolymersList tag with no payload' do
      expect(described_class.has_polymer_content?(empty_tag_molfile)).to be false
    end

    it 'is true for a PolymersList tag carrying template entries' do
      expect(described_class.has_polymer_content?(polymer_molfile)).to be true
    end

    it 'is false for blank input' do
      expect(described_class.has_polymer_content?(nil)).to be false
      expect(described_class.has_polymer_content?('')).to be false
    end

    it 'still reports the tag itself as present when it is empty' do
      expect(described_class.has_polymers_list_tag?(empty_tag_molfile)).to be true
    end
  end

  describe '.polymers_list_payload' do
    it 'returns the template entries of the block' do
      expect(described_class.polymers_list_payload(polymer_molfile))
        .to eq '17s/120.00-120.00 19/2/60.00-60.00'
    end

    it 'ignores the $$$$ record separator' do
      expect(described_class.polymers_list_payload(empty_tag_molfile)).to be_nil
    end
  end

  describe '.normalize_for_open_babel' do
    it 'appends a trailing newline when missing' do
      expect(described_class.normalize_for_open_babel("a\nb")).to eq "a\nb\n"
    end

    it 'leaves an already terminated molfile alone' do
      expect(described_class.normalize_for_open_babel("a\nb\n")).to eq "a\nb\n"
    end

    # The MDL header is positional: the counts line has to stay on row 4. Prepending a newline
    # here pushed it to row 5, Open Babel answered "Cannot read atom and bond count", and every
    # field the importer read back was blank.
    it 'does not shift the counts line off the fourth row' do
      cleaned = described_class.clean_molfile_for_inchikey(empty_tag_molfile)
      normalized = described_class.normalize_for_open_babel(cleaned)

      expect(normalized.lines[3]).to match(/V2000\s*\z/)
      expect(normalized).not_to start_with "\n"
    end

    it 'keeps a cleaned empty-tag molfile readable by Open Babel' do
      cleaned = described_class.clean_molfile_for_inchikey(empty_tag_molfile)
      info = Chemotion::OpenBabelService.molecule_info_from_molfile(
        described_class.normalize_for_open_babel(cleaned),
      )

      expect(info[:inchikey]).to eq 'LFQSCWFLJHTTHZ-UHFFFAOYSA-N'
      expect(info[:formula]).to eq 'C2H6O'
      expect(info[:is_partial]).to be false
    end
  end
end
