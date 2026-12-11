# frozen_string_literal: true

require 'rails_helper'

# An embargo bundle is published like any element, but it is never versioned and
# has no concept. With versioning on, refreshing its metadata used to call
# `concept.update!` on nil, which broke every review action on its submissions.
# A sample submitted before versioning was turned on has no concept either.
RSpec.describe Publication do
  let(:collection) { create(:collection, label: 'SV_2026-10-07') }
  let(:publication) do
    create(:publication, element: collection, element_type: 'Collection', state: Publication::STATE_ACCEPTED)
  end

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true'))
    allow(publication).to receive(:datacite_metadata_xml).and_return('<resource/>')
  end

  it 'is not concept-versioned' do
    expect(publication.concept_versioned?).to be(false)
  end

  describe '#persit_datacite_metadata_xml!' do
    it 'stores the metadata without a concept' do
      publication.persit_datacite_metadata_xml!

      expect(publication.reload.metadata_xml).to eq('<resource/>')
      expect(publication).not_to have_received(:datacite_metadata_xml).with(for_concept: true)
    end
  end

  describe '#transition_from_start_to_metadata_uploading!' do
    it 'moves on without a concept' do
      publication.transition_from_start_to_metadata_uploading!

      expect(publication.reload.state).to eq(Publication::STATE_DC_METADATA_UPLOADING)
    end
  end

  context 'with a sample that has no concept' do
    let(:publication) { create(:publication, element_type: 'Sample', state: Publication::STATE_ACCEPTED) }

    it 'is not concept-versioned' do
      expect(publication.concept_versioned?).to be(false)
    end

    it 'stores the metadata without a concept' do
      publication.persit_datacite_metadata_xml!

      expect(publication.reload.metadata_xml).to eq('<resource/>')
    end
  end

  context 'with a sample that has a concept' do
    let(:publication) { create(:publication, element_type: 'Sample', state: Publication::STATE_ACCEPTED) }

    before { publication.update!(concept: Concept.create_for_doi!(publication.doi)) }

    it 'is concept-versioned' do
      expect(publication.concept_versioned?).to be(true)
    end
  end
end
