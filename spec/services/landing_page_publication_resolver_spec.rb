# frozen_string_literal: true

require 'rails_helper'

describe LandingPagePublicationResolver do
  subject(:resolved) { described_class.call(path) }

  describe 'a molecule page with a sample DOI suffix' do
    let(:sample) { create(:sample) }
    let(:doi) { create(:doi, doiable: sample) }
    let!(:publication) { create(:publication, element: sample, doi: doi) }
    let(:path) { "/home/publications/molecules/#{sample.molecule_id}/#{doi.suffix}" }

    it { is_expected.to eq(publication) }

    context 'with a trailing slash' do
      let(:path) { "/home/publications/molecules/#{sample.molecule_id}/#{doi.suffix}/" }

      it { is_expected.to eq(publication) }
    end

    context 'when the publication is not completed' do
      before { publication.update!(state: Publication::STATE_PENDING) }

      it { is_expected.to be_nil }
    end
  end

  it 'returns nil for a molecule page without a suffix' do
    expect(described_class.call('/home/publications/molecules/1')).to be_nil
  end

  {
    'Reaction' => '/home/publications/reactions/%d',
    'Container' => '/home/publications/datasets/%d',
  }.each do |element_type, template|
    describe "a #{element_type} page" do
      let!(:publication) { create(:publication, element_type: element_type) }
      let(:path) { format(template, publication.element_id) }

      it { is_expected.to eq(publication) }
    end
  end

  describe 'a collection page' do
    let(:collection) { create(:collection) }
    let!(:publication) { create(:publication, element: collection) }
    let(:path) { "/home/collection/#{collection.id}" }

    it { is_expected.to eq(publication) }

    context 'when reached from its DOI' do
      let(:path) { "/home/publications/collections/#{collection.id}" }

      it { is_expected.to eq(publication) }
    end
  end

  # Its reserved DOI is never registered, so there is no DOI record for the page to describe.
  it 'returns nil for a scheme-only publication' do
    publication = create(:publication, element_type: 'Reaction', taggable_data: { 'scheme_only' => true })

    expect(described_class.call("/home/publications/reactions/#{publication.element_id}")).to be_nil
  end

  it 'returns nil for an unknown element id' do
    expect(described_class.call('/home/publications/reactions/0')).to be_nil
  end

  it 'returns nil for an id beyond the integer column' do
    expect(described_class.call('/home/publications/reactions/99999999999')).to be_nil
  end

  it 'returns nil for paths that are not landing pages' do
    expect(described_class.call('/home/publications')).to be_nil
    expect(described_class.call('/mydb')).to be_nil
  end
end
