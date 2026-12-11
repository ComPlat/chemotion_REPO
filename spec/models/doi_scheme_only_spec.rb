# frozen_string_literal: true

require 'rails_helper'

# Scheme-only DOIs are never registered, so they are reserved under their own key and take no
# number from the DOIs that are: no registered DOI suffix is skipped for them.
RSpec.describe Doi do
  let(:sample) { create(:sample) }
  let(:inchikey) { sample.molecule.inchikey }

  def scheme_only_sample
    create(:sample, molecule: sample.molecule).tap do |s|
      create(:publication, element: s, taggable_data: { 'scheme_only' => true })
    end
  end

  describe '.create_for_element!' do
    it 'keys a scheme-only sample apart from the registered DOIs of its molecule' do
      described_class.create_for_element!(sample)
      scheme_only = described_class.create_for_element!(scheme_only_sample)
      following = described_class.create_for_element!(create(:sample, molecule: sample.molecule))

      expect(scheme_only.suffix).to eq("scheme-only/#{inchikey}")
      expect(following.suffix).to eq("#{inchikey}.1")
    end

    # It gets its publication only once element_submit has reserved its DOI.
    it 'keys a product added to a scheme-only reaction during review' do
      reaction = create(:reaction)
      create(:publication, element: reaction, taggable_data: { 'scheme_only' => true })
      product = create(:sample, molecule: sample.molecule)
      ReactionsProductSample.create!(reaction: reaction, sample: product)

      expect(described_class.create_for_element!(product.reload).inchikey).to eq("scheme-only/#{inchikey}")
    end

    # Submission reserves the copy's DOI first, then creates its publication and reads it back.
    it 'leaves the publication of the element to be read afterwards' do
      reaction = create(:reaction)
      described_class.create_for_element!(reaction, 'reaction/KEY')
      publication = create(:publication, element: reaction)

      expect(reaction.publication).to eq(publication)
    end
  end

  describe '.create_for_analysis!' do
    it 'keys an analysis of a scheme-only product apart' do
      product = scheme_only_sample
      analysis = product.analyses.first
      analysis.update!(extended_metadata: { 'kind' => 'CHMO:0000593 | 1H NMR' })

      expect(described_class.create_for_analysis!(analysis).suffix).to eq("scheme-only/#{inchikey}/CHMO0000593")
    end
  end

  # Publishing#check_doi releases a reservation that no longer describes its element.
  it 'counts a reservation under the scheme-only key as describing its element' do
    product = scheme_only_sample

    expect(product.doi_current?(described_class.create_for_element!(product))).to be(true)
  end

  describe '#move_to_scheme_only!' do
    let!(:registered) { described_class.create_for_element!(sample).tap { |d| d.update!(minted: true) } }
    let!(:reserved) { described_class.create_for_element!(create(:sample, molecule: sample.molecule)) }

    it 'frees the number of an unregistered DOI' do
      reserved.move_to_scheme_only!

      expect(reserved.reload.suffix).to eq("scheme-only/#{inchikey}")
      expect(described_class.create_for_element!(create(:sample, molecule: sample.molecule)).suffix)
        .to eq("#{inchikey}.1")
    end

    it 'leaves a registered DOI alone' do
      registered.move_to_scheme_only!

      expect(registered.reload.suffix).to eq(inchikey)
    end
  end
end
