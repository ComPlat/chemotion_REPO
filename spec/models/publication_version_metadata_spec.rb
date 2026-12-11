# frozen_string_literal: true

require 'rails_helper'

# When a new version is published, the previous version's DataCite record has to learn about it
# (IsPreviousVersionOf); only the newest record knew the two were related.
RSpec.describe Publication do
  let(:mds) { instance_double(Repo::Datacite::Mds, doi_prefix: '10.5072', doi_domain: 'example.org') }
  let(:ok) { Net::HTTPCreated.new('1.1', '201', 'Created') }
  let(:publish_mode) { 'production' }
  let(:previous_sample) { create(:sample) }
  let(:previous) do
    create(:publication, element: previous_sample, state: Publication::STATE_COMPLETED, metadata_xml: '<old/>')
  end
  let(:sample) { create(:sample) }
  let(:publication) { create(:publication, element: sample, state: Publication::STATE_DC_DOI_REGISTERING) }

  before do
    stub_const('ENV', ENV.to_h.merge('REPO_VERSIONING' => 'true', 'PUBLISH_MODE' => publish_mode))
    allow(Repo::Datacite::Mds).to receive(:new).and_return(mds)
    allow(mds).to receive_messages(upload_metadata: ok, mint: ok)
    sample.tag.update!(taggable_data: { 'publication' => {}, 'previous_version' => { 'id' => previous_sample.id } })
  end

  describe '#refresh_registered_metadata!' do
    before { allow(previous).to receive(:datacite_metadata_xml).and_return('<new/>') }

    it 'uploads the regenerated record, then stores it', :aggregate_failures do
      expect(previous.refresh_registered_metadata!).to eq('<new/>')

      expect(mds).to have_received(:upload_metadata).with('<new/>')
      expect(previous.reload).to have_attributes(metadata_xml: '<new/>', oai_metadata_xml: '<new/>')
    end

    it 'stores the JSON-LD with it' do
      allow(previous).to receive(:json_ld).and_return('name' => 'refreshed')

      previous.refresh_registered_metadata!

      expect(previous.reload.json_ld_record).to eq('name' => 'refreshed')
    end

    it 'does nothing when the record is unchanged' do
      previous.update_columns(metadata_xml: '<new/>') # rubocop:disable Rails/SkipsModelValidations

      expect(previous.refresh_registered_metadata!).to be_nil
      expect(mds).not_to have_received(:upload_metadata)
    end

    context 'when DataCite rejects it' do
      let(:rejected) { Net::HTTPUnprocessableEntity.new('1.1', '422', 'Unprocessable') }

      before do
        allow(rejected).to receive(:body).and_return('bad')
        allow(mds).to receive(:upload_metadata).and_return(rejected)
      end

      it 'keeps the stored record, which still matches DataCite' do
        expect { previous.refresh_registered_metadata! }.to raise_error(/upload failed/)
        expect(previous.reload.metadata_xml).to eq('<old/>')
      end
    end

    context 'when DataCite is not called' do
      let(:publish_mode) { 'staging' }

      it 'only stores it' do
        previous.refresh_registered_metadata!

        expect(mds).not_to have_received(:upload_metadata)
        expect(previous.reload.metadata_xml).to eq('<new/>')
      end
    end
  end

  describe 'publishing a new version' do
    before do
      publication.update!(concept: Concept.create_for_doi!(publication.doi))
      publication.doi.update!(doiable: sample)
      allow(described_class).to receive(:find_by).and_call_original
      allow(described_class).to receive(:find_by)
        .with(element_type: 'Sample', element_id: previous_sample.id, state: Publication::STATE_COMPLETED)
        .and_return(previous)
      allow(previous).to receive(:datacite_metadata_xml).and_return('<succeeded/>')
    end

    it "refreshes the previous version's record" do
      publication.transition_from_doi_registering_to_registered!

      expect(previous.reload.metadata_xml).to eq('<succeeded/>')
    end

    it 'is not held up when that refresh fails' do
      allow(previous).to receive(:refresh_registered_metadata!).and_raise('DataCite down')

      publication.transition_from_doi_registering_to_registered!

      expect(publication.reload.state).to eq(Publication::STATE_DC_DOI_REGISTERED)
    end
  end
end
