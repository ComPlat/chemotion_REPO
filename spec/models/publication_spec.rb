# frozen_string_literal: true

require 'rails_helper'

# The embargo job drives publications through this chain one step at a time. What matters here is
# what happens on a RETRY: a run that dies part-way leaves its whole batch mid-chain, and the next
# attempt has to be able to pick it up.
RSpec.describe Publication do
  let(:publication) { create(:publication, state: state) }
  let(:state) { Publication::STATE_ACCEPTED }
  let(:regenerated) { '<?xml version="1.0"?><resource>regenerated</resource>' }

  describe '#rights_data' do
    let(:collection) { create(:collection) }

    it 'claims no licence for a collection without one' do
      publication = create(:publication, element: collection, taggable_data: { 'label' => 'bundle' })

      expect(publication.rights_data[:rightsIdentifier]).to be_blank
      expect(publication.json_ld_license).to be_nil
    end

    it 'keeps the licence a collection was given' do
      publication = create(:publication, element: collection, taggable_data: { 'license' => 'CC0' })

      expect(publication.rights_data[:rightsIdentifier]).to eq('CC0-1.0')
    end

    it 'keeps the repository default for an element without a licence' do
      expect(create(:publication, element_type: 'Reaction').rights_data[:rightsIdentifier]).to eq('CC-BY-SA-4.0')
    end
  end

  describe '#store_json_ld!' do
    let(:state) { Publication::STATE_COMPLETED }

    before { publication.update_columns(published_at: Time.utc(2026, 10, 15)) } # rubocop:disable Rails/SkipsModelValidations

    it 'writes the JSON-LD beside the zip archives and records where' do
      allow(publication).to receive(:json_ld).and_return('name' => 'built')

      publication.store_json_ld!

      relative = publication.reload.taggable_data['json_ld_file_path']
      expect(relative).to match(%r{\Azip/jsonld/2026/10/publication_Sample_#{publication.id}_\h{16}\.jsonld\z})
      expect(JSON.parse(JsonLdFile.public_dir.join(relative).read)).to eq('name' => 'built')
      expect(publication.json_ld_record).to eq('name' => 'built')
    end

    it 'keeps the file where it is when it is written again' do
      allow(publication).to receive(:json_ld).and_return('name' => 'built')
      publication.store_json_ld!
      path = publication.json_ld_file_path

      allow(publication).to receive(:json_ld).and_return('name' => 'rebuilt')
      publication.store_json_ld!

      expect(publication.reload.json_ld_file_path).to eq(path)
      expect(publication.json_ld_record).to eq('name' => 'rebuilt')
    end

    it 'keeps the file another process wrote first' do
      stale = described_class.find(publication.id)
      allow(publication).to receive(:json_ld).and_return('name' => 'first')
      publication.store_json_ld!
      allow(stale).to receive(:json_ld).and_return('name' => 'second')

      stale.store_json_ld!

      expect(stale.json_ld_file_path).to eq(publication.json_ld_file_path)
      expect(Dir[JsonLdFile.public_dir.join('zip/jsonld/**/*')].count { |f| File.file?(f) }).to eq(1)
    end

    it 'gives each publication its own token' do
      other = create(:publication, state: state, published_at: publication.published_at)
      [publication, other].each do |pub|
        allow(pub).to receive(:json_ld).and_return('name' => 'built')
        pub.store_json_ld!
      end

      tokens = [publication, other].map { |pub| pub.json_ld_file_path[/_(\h{16})\.jsonld\z/, 1] }
      expect(tokens.uniq.size).to eq(2)
    end

    it 'keeps @context first' do
      allow(publication).to receive(:json_ld).and_return('@context' => 'https://schema.org', '@id' => 'x')

      publication.store_json_ld!

      expect(publication.reload.json_ld_record.keys.first).to eq('@context')
    end

    it 'leaves the rest of taggable_data as it is in the database' do
      allow(publication).to receive(:json_ld).and_return('name' => 'built')
      described_class.where(id: publication.id).update_all("taggable_data = '{\"doi\": \"elsewhere\"}'") # rubocop:disable Rails/SkipsModelValidations

      publication.store_json_ld!

      expect(publication.reload.taggable_data).to include('doi' => 'elsewhere', 'json_ld_file_path' => be_present)
    end

    it 'removes the file when there is no JSON-LD' do
      allow(publication).to receive(:json_ld).and_return('name' => 'old')
      publication.store_json_ld!
      path = publication.json_ld_file_path
      allow(publication).to receive(:json_ld).and_return({})

      publication.store_json_ld!

      expect(File).not_to exist(path)
      expect(publication.reload.json_ld_record).to be_nil
    end

    it 'leaves a collection alone, which has no JSON-LD' do
      bundle = create(:publication, element: create(:collection), taggable_data: { 'label' => 'AB' })
      allow(bundle).to receive(:json_ld)

      bundle.store_json_ld!

      expect(bundle).not_to have_received(:json_ld)
      expect(bundle.reload.taggable_data).to eq('label' => 'AB')
    end

    context 'when a term had no OLS answer', :active_job do
      before do
        allow(publication).to receive(:json_ld) do
          publication.json_ld_service.ols_missed = true
          { 'name' => 'without OLS' }
        end
      end

      it 'stores what it has and queues a retry', :aggregate_failures do
        retry_at = a_value_within(1.minute).of(StoreJsonLdJob::RETRY_AFTER.from_now)
        expect { publication.store_json_ld! }.to have_enqueued_job(StoreJsonLdJob).with(publication.id).at(retry_at)
        expect(publication.json_ld_record).to eq('name' => 'without OLS')
      end

      it 'leaves the retry to the caller when told so' do
        expect { publication.store_json_ld!(retry_ols: false) }.not_to have_enqueued_job(StoreJsonLdJob)
      end
    end

    it 'queues no retry when OLS answered every term', :active_job do
      allow(publication).to receive(:json_ld).and_return('name' => 'built')
      publication.json_ld_service.ols_missed = true # from an earlier build

      expect { publication.store_json_ld! }.not_to have_enqueued_job(StoreJsonLdJob)
    end

    it 'says whether it wrote the file' do
      allow(publication).to receive(:json_ld).and_return('name' => 'built')
      expect(publication.store_json_ld!).to be(true)

      allow(publication).to receive(:json_ld).and_raise(StandardError, 'OLS down')
      expect(publication.store_json_ld!).to be(false)
    end

    it 'does not fail publishing when the JSON-LD cannot be built' do
      allow(publication).to receive(:json_ld).and_raise(StandardError, 'OLS down')

      expect { publication.store_json_ld! }.not_to raise_error
      expect(publication.reload.json_ld_record).to be_nil
    end
  end

  describe '#valid_transition' do
    it 'enters metadata uploading from accepted' do
      expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADING)).to be true
    end

    # The point of the re-entrancy: transition_from_start_to_metadata_uploading! is what rebuilds
    # metadata_xml, so a batch stranded here by a failed run must be allowed through it again --
    # otherwise the retry re-uploads the document DataCite already rejected and a deployed fix
    # never reaches the records that need it.
    context 'when a previous run left the publication mid-upload' do
      let(:state) { Publication::STATE_DC_METADATA_UPLOADING }

      it 're-enters metadata uploading' do
        expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADING)).to be true
      end

      it 'regenerates metadata_xml instead of keeping the document that failed' do
        publication.update!(metadata_xml: '<resource>stale</resource>')
        allow(publication).to receive(:datacite_metadata_xml).and_return(regenerated)

        publication.transition_from_start_to_metadata_uploading!

        expect(publication.reload.metadata_xml).to eq(regenerated)
      end
    end

    # Everything before acceptance stays out: those have no business being pushed to DataCite.
    it 'refuses to enter metadata uploading from a pre-acceptance state' do
      [Publication::STATE_PENDING, Publication::STATE_REVIEWED, Publication::STATE_DECLINED].each do |from|
        publication.update!(state: from)
        expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADING)).to be false
      end
    end

    # The rest of the chain must stay strictly linear -- only the uploading step is re-entrant.
    it 'keeps the following steps single-entry' do
      publication.update!(state: Publication::STATE_DC_METADATA_UPLOADED)
      expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADED)).to be false

      publication.update!(state: Publication::STATE_DC_DOI_REGISTERED)
      expect(publication.valid_transition(Publication::STATE_DC_DOI_REGISTERED)).to be false
    end

    it 'still advances to uploaded only from uploading' do
      publication.update!(state: Publication::STATE_DC_METADATA_UPLOADING)
      expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADED)).to be true

      publication.update!(state: Publication::STATE_ACCEPTED)
      expect(publication.valid_transition(Publication::STATE_DC_METADATA_UPLOADED)).to be false
    end
  end
end
